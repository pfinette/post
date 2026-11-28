// Gmail over REST. OAuth for a desktop client with a loopback redirect and
// PKCE, then three calls: list unread inbox mail, read its headers, trash it.

use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::path::PathBuf;
use std::time::{Duration, Instant};

const SCOPE: &str = "https://www.googleapis.com/auth/gmail.modify";
const API: &str = "https://gmail.googleapis.com/gmail/v1/users/me";
const AUTH_URL: &str = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
const KEYCHAIN_SERVICE: &str = "local.post";
const KEYCHAIN_ACCOUNT: &str = "gmail-refresh-token";
const SIGN_IN_WAIT: Duration = Duration::from_secs(300);

#[derive(Clone, Debug, PartialEq)]
pub struct Mail {
    pub id: String,
    pub thread: String,
    pub from: String,
    pub subject: String,
    /// Arrival, in epoch seconds.
    pub at: i64,
}

#[derive(Debug)]
pub enum Fail {
    /// The refresh token is gone or revoked. Sign in again.
    Auth,
    Other(String),
}

// An API 401 means a stale access token, not a lost sign-in. Only the token
// endpoint decides that the refresh token is gone.
impl From<ureq::Error> for Fail {
    fn from(e: ureq::Error) -> Fail {
        Fail::Other(e.to_string())
    }
}

pub type Res<T> = Result<T, Fail>;

fn other(e: impl ToString) -> Fail {
    Fail::Other(e.to_string())
}

pub fn config_dir() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".config/post")
}

pub fn client_path() -> PathBuf {
    config_dir().join("client.json")
}

/// The OAuth client Google Cloud hands out as a JSON download.
pub struct Client {
    id: String,
    secret: String,
}

pub fn load_client() -> Option<Client> {
    let v: Value = serde_json::from_slice(&std::fs::read(client_path()).ok()?).ok()?;
    let c = v.get("installed").or_else(|| v.get("web"))?;
    Some(Client {
        id: c["client_id"].as_str()?.to_string(),
        secret: c["client_secret"].as_str()?.to_string(),
    })
}

fn keychain() -> Option<keyring::Entry> {
    keyring::Entry::new(KEYCHAIN_SERVICE, KEYCHAIN_ACCOUNT).ok()
}

pub struct Gmail {
    client: Client,
    refresh: String,
    access: Option<(String, Instant)>,
    agent: ureq::Agent,
    pub email: String,
}

fn agent() -> ureq::Agent {
    ureq::Agent::config_builder()
        .timeout_global(Some(Duration::from_secs(30)))
        .build()
        .into()
}

impl Gmail {
    /// The refresh token in the Keychain, if there is one. No network, so an
    /// offline start still reaches the schedule.
    pub fn stored(client: Client) -> Res<Gmail> {
        let refresh = keychain().and_then(|k| k.get_password().ok()).ok_or(Fail::Auth)?;
        Ok(Gmail::new(client, refresh))
    }

    fn new(client: Client, refresh: String) -> Gmail {
        Gmail { client, refresh, access: None, agent: agent(), email: String::new() }
    }

    /// Run Google's consent screen in the browser and keep the refresh token.
    pub fn sign_in(client: Client) -> Res<Gmail> {
        let listener = TcpListener::bind("127.0.0.1:0").map_err(other)?;
        let redirect = format!("http://127.0.0.1:{}", listener.local_addr().map_err(other)?.port());
        let verifier = random(32);
        let challenge = URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));
        let state = random(16);
        let url = format!(
            "{AUTH_URL}?{}",
            form(&[
                ("client_id", &client.id),
                ("redirect_uri", &redirect),
                ("response_type", "code"),
                ("scope", SCOPE),
                ("code_challenge", &challenge),
                ("code_challenge_method", "S256"),
                ("state", &state),
                ("access_type", "offline"),
                ("prompt", "consent"),
            ])
        );
        std::process::Command::new("open").arg(&url).status().map_err(other)?;
        let code = wait_for_code(&listener, &state)?;

        let mut resp = agent().post(TOKEN_URL).send_form([
            ("code", code.as_str()),
            ("client_id", &client.id),
            ("client_secret", &client.secret),
            ("redirect_uri", &redirect),
            ("grant_type", "authorization_code"),
            ("code_verifier", &verifier),
        ])?;
        let v: Value = resp.body_mut().read_json()?;
        let refresh = v["refresh_token"].as_str().ok_or_else(|| other("Google sent no refresh token"))?;
        keychain()
            .ok_or_else(|| other("Keychain unavailable"))?
            .set_password(refresh)
            .map_err(other)?;
        Ok(Gmail::new(client, refresh.to_string()))
    }

    fn token(&mut self) -> Res<String> {
        if let Some((t, until)) = &self.access {
            if Instant::now() < *until {
                return Ok(t.clone());
            }
        }
        let resp = self.agent.post(TOKEN_URL).send_form([
            ("client_id", self.client.id.as_str()),
            ("client_secret", &self.client.secret),
            ("refresh_token", &self.refresh),
            ("grant_type", "refresh_token"),
        ]);
        let v: Value = match resp {
            Ok(mut r) => r.body_mut().read_json()?,
            // Google answers 400 invalid_grant when the token was revoked or expired.
            Err(ureq::Error::StatusCode(400 | 401)) => return Err(Fail::Auth),
            Err(e) => return Err(e.into()),
        };
        let t = v["access_token"].as_str().ok_or_else(|| other("no access token"))?.to_string();
        let life = v["expires_in"].as_u64().unwrap_or(3600).saturating_sub(60);
        self.access = Some((t.clone(), Instant::now() + Duration::from_secs(life)));
        Ok(t)
    }

    fn get(&mut self, url: &str, query: &[(&str, &str)]) -> Res<Value> {
        let auth = format!("Bearer {}", self.token()?);
        let mut req = self.agent.get(url).header("Authorization", &auth);
        for (k, v) in query {
            req = req.query(*k, *v);
        }
        let mut resp = req.call().inspect_err(|_| self.access = None)?;
        Ok(resp.body_mut().read_json()?)
    }

    /// Unread inbox mail that arrived in [after, before) (epoch seconds), newest first.
    pub fn unread_between(&mut self, after: i64, before: i64) -> Res<Vec<Mail>> {
        if self.email.is_empty() {
            let profile = self.get(&format!("{API}/profile"), &[])?;
            self.email = profile["emailAddress"].as_str().unwrap_or_default().to_string();
        }
        // shortcut: one page of 100, enough for an hour of mail; page through if a round ever tops it.
        let q = format!("in:inbox is:unread after:{after} before:{before}");
        let list = self.get(&format!("{API}/messages"), &[("q", &q), ("maxResults", "100")])?;
        let mut out = Vec::new();
        for m in list["messages"].as_array().into_iter().flatten() {
            let Some(id) = m["id"].as_str() else { continue };
            let v = self.get(
                &format!("{API}/messages/{id}"),
                &[("format", "metadata"), ("metadataHeaders", "From"), ("metadataHeaders", "Subject")],
            )?;
            let header = |name: &str| {
                v["payload"]["headers"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|h| h["name"].as_str().is_some_and(|n| n.eq_ignore_ascii_case(name)))
                    .and_then(|h| h["value"].as_str())
                    .unwrap_or_default()
                    .to_string()
            };
            out.push(Mail {
                id: id.to_string(),
                thread: v["threadId"].as_str().unwrap_or(id).to_string(),
                from: sender_name(&header("From")),
                subject: header("Subject"),
                at: v["internalDate"].as_str().and_then(|s| s.parse::<i64>().ok()).unwrap_or(0) / 1000,
            });
        }
        out.sort_by(|a, b| b.at.cmp(&a.at));
        Ok(out)
    }

    /// Move one message to Trash, where Gmail keeps it for 30 days.
    pub fn trash(&mut self, id: &str) -> Res<()> {
        let auth = format!("Bearer {}", self.token()?);
        self.agent
            .post(format!("{API}/messages/{id}/trash"))
            .header("Authorization", &auth)
            .send_empty()
            .inspect_err(|_| self.access = None)?;
        Ok(())
    }
}

/// Forget the stored sign-in.
pub fn sign_out() {
    if let Some(k) = keychain() {
        let _ = k.delete_credential();
    }
}

/// Accept loopback requests until Google redirects back with our `state`.
fn wait_for_code(listener: &TcpListener, state: &str) -> Res<String> {
    listener.set_nonblocking(true).map_err(other)?;
    let deadline = Instant::now() + SIGN_IN_WAIT;
    while Instant::now() < deadline {
        let mut stream = match listener.accept() {
            Ok((s, _)) => s,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                std::thread::sleep(Duration::from_millis(200));
                continue;
            }
            Err(e) => return Err(other(e)),
        };
        stream.set_nonblocking(false).map_err(other)?;
        // Browsers open idle preconnect sockets. Drop them instead of blocking on them.
        stream.set_read_timeout(Some(Duration::from_secs(2))).map_err(other)?;
        let mut line = String::new();
        if BufReader::new(&stream).read_line(&mut line).is_err() {
            continue;
        }
        let path = line.split_whitespace().nth(1).unwrap_or_default();
        let params = parse_query(path.split_once('?').map(|(_, q)| q).unwrap_or_default());
        let get = |k: &str| params.iter().find(|(n, _)| n == k).map(|(_, v)| v.clone());

        // Browsers also ask for /favicon.ico. Only the redirect carries our state.
        if get("state").as_deref() != Some(state) {
            let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
            continue;
        }
        let (body, result) = match (get("code"), get("error")) {
            (Some(code), _) => ("Post is signed in. You can close this tab.", Ok(code)),
            (_, err) => ("Sign-in was cancelled. Try again from Post.", Err(other(err.unwrap_or_default()))),
        };
        let _ = write!(
            stream,
            "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        );
        return result;
    }
    Err(other("Sign-in timed out"))
}

/// The display name from a From header, or the address when there is none.
pub fn sender_name(from: &str) -> String {
    let from = from.trim();
    let name = match from.find('<') {
        Some(i) => from[..i].trim().trim_matches('"').trim(),
        None => "",
    };
    if !name.is_empty() {
        return name.to_string();
    }
    from.trim_matches(|c| c == '<' || c == '>').to_string()
}

fn random(bytes: usize) -> String {
    let mut buf = vec![0u8; bytes];
    getrandom::fill(&mut buf).expect("system randomness");
    URL_SAFE_NO_PAD.encode(buf)
}

fn form(pairs: &[(&str, &str)]) -> String {
    pairs.iter().map(|(k, v)| format!("{}={}", encode(k), encode(v))).collect::<Vec<_>>().join("&")
}

pub fn encode(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

fn parse_query(q: &str) -> Vec<(String, String)> {
    q.split('&')
        .filter_map(|pair| pair.split_once('='))
        .map(|(k, v)| (decode(k), decode(v)))
        .collect()
}

fn decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < b.len() => {
                let hex = |c: u8| (c as char).to_digit(16);
                match (hex(b[i + 1]), hex(b[i + 2])) {
                    (Some(hi), Some(lo)) => {
                        out.push((hi * 16 + lo) as u8);
                        i += 2;
                    }
                    _ => out.push(b'%'),
                }
            }
            c => out.push(c),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sender_name_prefers_the_display_name() {
        assert_eq!(sender_name("\"Jane Doe\" <jane@example.com>"), "Jane Doe");
        assert_eq!(sender_name("Jane Doe <jane@example.com>"), "Jane Doe");
        assert_eq!(sender_name("<jane@example.com>"), "jane@example.com");
        assert_eq!(sender_name("jane@example.com"), "jane@example.com");
    }

    #[test]
    fn query_round_trips() {
        let q = form(&[("state", "a+b/c"), ("code", "4/0Ab cd")]);
        assert_eq!(
            parse_query(&q),
            vec![("state".into(), "a+b/c".into()), ("code".into(), "4/0Ab cd".into())]
        );
        assert_eq!(decode("100%"), "100%");
    }
}
