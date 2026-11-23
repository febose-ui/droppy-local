//! `MCPProtocol` + `MCPEngine` + `MCPToolRegistry` + `MCPArguments` — the
//! loopback MCP server's transport-independent core. Sockets, the approval
//! card and the services behind each tool stay seams; framing, validation
//! and dispatch are 1:1 with the Swift.

use serde_json::{json, Map, Value};
use std::sync::Arc;

pub const MAX_REQUEST_BYTES: usize = 64 * 1024;

const METHODS: [&str; 3] = ["initialize", "tools/list", "tools/call"];
const TOP_LEVEL_KEYS: [&str; 5] = ["jsonrpc", "id", "method", "params", "token"];

#[derive(Clone, Debug, PartialEq)]
pub struct McpRequest {
    pub id: i64,
    pub method: String,
    pub token: String,
    pub params: Map<String, Value>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum ProtocolError {
    TooLarge,
    MalformedJson,
    NotObject,
    InvalidVersion,
    InvalidId,
    InvalidMethod,
    MissingToken,
    UnexpectedTopLevelKey(String),
    InvalidParams(String),
}

/// `message(for:)` — the copy the client sees for each protocol failure.
pub fn error_message(error: &ProtocolError) -> String {
    match error {
        ProtocolError::TooLarge => "Request is too large.".to_string(),
        ProtocolError::MalformedJson | ProtocolError::NotObject => {
            "Request is not a JSON object.".to_string()
        }
        ProtocolError::InvalidVersion => "Unsupported jsonrpc version.".to_string(),
        ProtocolError::InvalidId => "Request id must be an integer.".to_string(),
        ProtocolError::InvalidMethod => "Unknown method.".to_string(),
        ProtocolError::MissingToken => "A token is required.".to_string(),
        ProtocolError::UnexpectedTopLevelKey(key) => format!("Unexpected field: {key}."),
        ProtocolError::InvalidParams(detail) => format!("Invalid params: {detail}."),
    }
}

/// Strictly validated request: ≤64KiB, JSON object, no extra top-level keys,
/// `jsonrpc: "2.0"`, integer id, known method, non-empty token, object params.
pub fn decode_request(data: &[u8]) -> Result<McpRequest, ProtocolError> {
    if data.len() > MAX_REQUEST_BYTES {
        return Err(ProtocolError::TooLarge);
    }
    let raw: Value = serde_json::from_slice(data).map_err(|_| ProtocolError::MalformedJson)?;
    let object = raw.as_object().ok_or(ProtocolError::NotObject)?;
    // Sorted first unexpected key, so the error is deterministic.
    let mut extra: Vec<&String> = object
        .keys()
        .filter(|k| !TOP_LEVEL_KEYS.contains(&k.as_str()))
        .collect();
    extra.sort();
    if let Some(key) = extra.first() {
        return Err(ProtocolError::UnexpectedTopLevelKey((*key).clone()));
    }
    if object.get("jsonrpc").and_then(|v| v.as_str()) != Some("2.0") {
        return Err(ProtocolError::InvalidVersion);
    }
    // `object["id"] as? Int` — an integer, and JSON "1.0" still counts.
    let id = match object.get("id") {
        Some(Value::Number(n)) => n
            .as_i64()
            .or_else(|| n.as_f64().filter(|f| f.fract() == 0.0).map(|f| f as i64))
            .ok_or(ProtocolError::InvalidId)?,
        _ => return Err(ProtocolError::InvalidId),
    };
    let method = object
        .get("method")
        .and_then(|v| v.as_str())
        .filter(|m| METHODS.contains(m))
        .ok_or(ProtocolError::InvalidMethod)?
        .to_string();
    let token = object
        .get("token")
        .and_then(|v| v.as_str())
        .filter(|t| !t.is_empty())
        .ok_or(ProtocolError::MissingToken)?
        .to_string();
    let params = match object.get("params") {
        None => Map::new(),
        Some(Value::Object(m)) => m.clone(),
        Some(_) => {
            return Err(ProtocolError::InvalidParams(
                "params must be an object".into(),
            ))
        }
    };
    Ok(McpRequest {
        id,
        method,
        token,
        params,
    })
}

/// `parseToolCall` — non-empty `name`, optional object `arguments`.
pub fn parse_tool_call(
    params: &Map<String, Value>,
) -> Result<(String, Map<String, Value>), ProtocolError> {
    let name = params
        .get("name")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .ok_or_else(|| ProtocolError::InvalidParams("name must be a non-empty string".into()))?
        .to_string();
    let arguments = match params.get("arguments") {
        None => Map::new(),
        Some(Value::Object(m)) => m.clone(),
        Some(_) => {
            return Err(ProtocolError::InvalidParams(
                "arguments must be an object".into(),
            ))
        }
    };
    Ok((name, arguments))
}

/// JSON with sorted keys, like `JSONSerialization` `.sortedKeys`.
fn encode(object: Value) -> Vec<u8> {
    fn sorted(v: &Value) -> String {
        match v {
            Value::Object(m) => {
                let mut keys: Vec<&String> = m.keys().collect();
                keys.sort();
                let inner: Vec<String> = keys
                    .iter()
                    .map(|k| format!("{}:{}", serde_json::to_string(k).unwrap(), sorted(&m[*k])))
                    .collect();
                format!("{{{}}}", inner.join(","))
            }
            Value::Array(a) => {
                format!("[{}]", a.iter().map(sorted).collect::<Vec<_>>().join(","))
            }
            other => serde_json::to_string(other).unwrap(),
        }
    }
    sorted(&object).into_bytes()
}

pub fn encode_result(id: i64, result: Value) -> Vec<u8> {
    encode(json!({ "jsonrpc": "2.0", "id": id, "result": result }))
}

pub fn encode_error(id: Option<i64>, code: i64, message: &str) -> Vec<u8> {
    let id_json = id.map(Value::from).unwrap_or(Value::Null);
    encode(
        json!({ "jsonrpc": "2.0", "id": id_json, "error": { "code": code, "message": message } }),
    )
}

/// Constant-time compare of the shared secret — never short-circuits.
pub fn constant_time_equal(lhs: &str, rhs: &str) -> bool {
    let (a, b) = (lhs.as_bytes(), rhs.as_bytes());
    let mut diff = a.len() ^ b.len();
    for i in 0..a.len().max(b.len()) {
        let (l, r) = (*a.get(i).unwrap_or(&0), *b.get(i).unwrap_or(&0));
        diff |= (l ^ r) as usize;
    }
    diff == 0
}

// MARK: - MCPArguments

pub mod args {
    use super::{Map, ProtocolError, Value};

    pub fn string(
        key: &str,
        args: &Map<String, Value>,
        max_length: usize,
    ) -> Result<String, ProtocolError> {
        let value = args
            .get(key)
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| {
                ProtocolError::InvalidParams(format!("{key} must be a non-empty string"))
            })?;
        if value.chars().count() > max_length {
            return Err(ProtocolError::InvalidParams(format!("{key} is too long")));
        }
        Ok(value.to_string())
    }

    pub fn optional_string(
        key: &str,
        args: &Map<String, Value>,
        max_length: usize,
    ) -> Result<Option<String>, ProtocolError> {
        let Some(value) = args.get(key) else {
            return Ok(None);
        };
        let Some(text) = value.as_str() else {
            return Err(ProtocolError::InvalidParams(format!(
                "{key} must be a string"
            )));
        };
        if text.chars().count() > max_length {
            return Err(ProtocolError::InvalidParams(format!("{key} is too long")));
        }
        Ok(Some(text.to_string()))
    }

    /// Absolute paths only — no NULs, ≤ `max` entries.
    pub fn paths(
        key: &str,
        args: &Map<String, Value>,
        max: usize,
    ) -> Result<Vec<String>, ProtocolError> {
        let raw = args
            .get(key)
            .and_then(|v| v.as_array())
            .filter(|a| !a.is_empty() && a.iter().all(|v| v.is_string()))
            .ok_or_else(|| {
                ProtocolError::InvalidParams(format!("{key} must be a non-empty array of paths"))
            })?;
        if raw.len() > max {
            return Err(ProtocolError::InvalidParams("too many paths".into()));
        }
        let paths: Vec<String> = raw
            .iter()
            .map(|v| v.as_str().unwrap().trim().to_string())
            .collect();
        if !paths
            .iter()
            .all(|p| p.starts_with('/') && !p.contains('\0'))
        {
            return Err(ProtocolError::InvalidParams(format!(
                "{key} must contain absolute paths"
            )));
        }
        Ok(paths)
    }

    /// `seconds` — every numeric form, finite, 1…86400.
    pub fn seconds(args: &Map<String, Value>) -> Result<f64, ProtocolError> {
        let value = args.get("seconds").and_then(|v| {
            v.as_f64()
                .or_else(|| v.as_i64().map(|i| i as f64))
                .or_else(|| v.as_u64().map(|u| u as f64))
        });
        match value {
            Some(v) if v.is_finite() && (1.0..=86_400.0).contains(&v) => Ok(v),
            _ => Err(ProtocolError::InvalidParams(
                "seconds must be between 1 and 86400".into(),
            )),
        }
    }
}

// MARK: - MCPToolResult

/// A tool's reply: `payload` is the JSON-RPC `result` object. The Swift
/// constructor always writes `isError`, so every payload carries it.
pub fn result_text(message: &str) -> Value {
    json!({ "content": [{ "type": "text", "text": message }], "isError": false })
}

pub fn result_json(object: Value, summary: &str) -> Value {
    json!({ "content": [{ "type": "text", "text": summary }], "structuredContent": object, "isError": false })
}

pub fn result_failure(message: &str) -> Value {
    json!({ "content": [{ "type": "text", "text": message }], "isError": true })
}

// MARK: - MCPToolRegistry

pub struct ToolDescriptor {
    pub name: &'static str,
    pub description: &'static str,
    pub read_only: bool,
    pub input_schema: Value,
}

fn schema(properties: Value, required: &[&str]) -> Value {
    json!({ "type": "object", "properties": properties, "required": required })
}

/// The eight locally exposed tools, in registry order.
pub fn tools() -> Vec<ToolDescriptor> {
    vec![
        ToolDescriptor {
            name: "tray.list",
            description: "List the files parked in the Droppy Basket (bounded to 25).",
            read_only: true,
            input_schema: json!({ "type": "object", "properties": {} }),
        },
        ToolDescriptor {
            name: "tray.add",
            description:
                "Park local files, by absolute path, in the Droppy Basket. Requires approval.",
            read_only: false,
            input_schema: schema(
                json!({ "paths": { "type": "array", "items": { "type": "string" }, "maxItems": 16 } }),
                &["paths"],
            ),
        },
        ToolDescriptor {
            name: "clipboard.list",
            description:
                "List recent clips as short previews (bounded to 30). Copy by id for the full text.",
            read_only: true,
            input_schema: json!({ "type": "object", "properties": {} }),
        },
        ToolDescriptor {
            name: "clipboard.copy",
            description: "Copy a saved clip, by id, to this Mac's pasteboard. Requires approval.",
            read_only: false,
            input_schema: schema(json!({ "id": { "type": "string" } }), &["id"]),
        },
        ToolDescriptor {
            name: "transform.ops",
            description: "List the Transform operations this build offers. Read-only.",
            read_only: true,
            input_schema: json!({ "type": "object", "properties": {} }),
        },
        ToolDescriptor {
            name: "timer.start",
            description: "Start a countdown of 1 to 86400 seconds. Requires approval.",
            read_only: false,
            input_schema: schema(
                json!({ "seconds": { "type": "number", "minimum": 1, "maximum": 86400 }, "label": { "type": "string" } }),
                &["seconds"],
            ),
        },
        ToolDescriptor {
            name: "timer.stop",
            description: "Stop a countdown by id. Requires approval.",
            read_only: false,
            input_schema: schema(json!({ "id": { "type": "string" } }), &["id"]),
        },
        ToolDescriptor {
            name: "timer.status",
            description: "Show running countdowns (bounded to 8). Read-only.",
            read_only: true,
            input_schema: json!({ "type": "object", "properties": {} }),
        },
    ]
}

pub fn tool_named(name: &str) -> Option<ToolDescriptor> {
    tools().into_iter().find(|t| t.name == name)
}

/// `listPayload` — the `tools/list` result.
pub fn list_payload() -> Value {
    let all = tools();
    let entries: Vec<Value> = all
        .iter()
        .map(|t| json!({ "name": t.name, "description": t.description, "inputSchema": t.input_schema }))
        .collect();
    result_json(
        json!({ "tools": entries }),
        &format!("{} local tools", all.len()),
    )
}

// MARK: - MCPEngine

/// The service behind each tool — the shell supplies this (main-actor hops
/// are a transport concern, not a protocol one).
pub trait McpToolProvider {
    fn perform(&self, name: &str, arguments: &Map<String, Value>) -> Result<Value, String>;
}

/// `Arc<P>` satisfies the trait so a server can share one provider between
/// the engine it rebuilds on every `run()` and anything else holding it.
impl<P: McpToolProvider> McpToolProvider for Arc<P> {
    fn perform(&self, name: &str, arguments: &Map<String, Value>) -> Result<Value, String> {
        (**self).perform(name, arguments)
    }
}

/// Transport-independent request handling. `on_write_approval` is the
/// notch's one-shot approval gate: absent or false ⇒ the write is refused.
pub struct McpEngine<P: McpToolProvider> {
    token: String,
    provider: P,
    pub on_write_approval: Option<Arc<dyn Fn() -> bool + Send + Sync>>,
}

impl<P: McpToolProvider> McpEngine<P> {
    pub fn new(token: impl Into<String>, provider: P) -> Self {
        Self {
            token: token.into(),
            provider,
            on_write_approval: None,
        }
    }

    /// Read access to the provider — tests assert on what was performed.
    pub fn provider(&self) -> &P {
        &self.provider
    }

    pub fn configure_approval(&mut self, callback: Option<Arc<dyn Fn() -> bool + Send + Sync>>) {
        self.on_write_approval = callback;
    }

    /// `handle(_:)` — bytes in, bytes out; errors always JSON-RPC encoded.
    pub fn handle(&self, data: &[u8]) -> Vec<u8> {
        let request = match decode_request(data) {
            Ok(r) => r,
            Err(e) => return encode_error(None, -32_600, &error_message(&e)),
        };
        if !constant_time_equal(&request.token, &self.token) {
            return encode_error(Some(request.id), -32_001, "Unauthorized token.");
        }
        match request.method.as_str() {
            "initialize" => encode_result(
                request.id,
                json!({
                    "protocolVersion": "2024-11-05",
                    "serverInfo": { "name": "droppy-local", "version": "1.0.0" },
                    "capabilities": { "tools": { "listChanged": false } }
                }),
            ),
            "tools/list" => encode_result(request.id, list_payload()),
            "tools/call" => match parse_tool_call(&request.params) {
                Err(e) => encode_error(Some(request.id), -32_600, &error_message(&e)),
                Ok((name, arguments)) => {
                    let Some(tool) = tool_named(&name) else {
                        return encode_result(
                            request.id,
                            result_failure(&format!("Unknown tool: {name}")),
                        );
                    };
                    if !tool.read_only {
                        let approved = self.on_write_approval.as_ref().is_some_and(|f| f());
                        if !approved {
                            return encode_result(
                                request.id,
                                result_failure("Write approval was denied or timed out."),
                            );
                        }
                    }
                    match self.provider.perform(&name, &arguments) {
                        Ok(payload) => encode_result(request.id, payload),
                        Err(_) => encode_error(Some(request.id), -32_600, "Invalid request."),
                    }
                }
            },
            _ => encode_error(Some(request.id), -32_601, "Unknown method."),
        }
    }
}

// MARK: - IntegrationSettings

/// `settings.integrations.mcpEnabled` — the local MCP server is OFF until
/// the owner switches it on; nothing registers a `true` default.
pub const MCP_ENABLED_KEY: &str = "settings.integrations.mcpEnabled";

/// `isMCPEnabled` — absent/false → off. `get` is the prefs seam.
pub fn is_mcp_enabled(get: impl Fn(&str) -> Option<bool>) -> bool {
    get(MCP_ENABLED_KEY).unwrap_or(false)
}

/// `IntegrationServiceConfiguration` — the Finder Service and URL scheme
/// declared in `Info.plist`; kept here so code, plist and tests can't drift.
pub const URL_SCHEME: &str = "droppy-local";
pub const SERVICE_PORT_NAME: &str = "DroppyLocalService";
pub const SERVICE_MESSAGE: &str = "addFilesToDroppyTray:";
pub const SERVICE_MENU_ITEM: &str = "Send to Droppy Local Basket";
pub const FILE_URL_TYPE: &str = "public.file-url";

// MARK: - IntegrationTimerStore

/// A small in-memory countdown store for the MCP timer tools. `now` is
/// injected (epoch seconds) so the countdown arithmetic never waits.
pub struct IntegrationTimerStore {
    entries: std::collections::HashMap<String, (String, f64)>,
    now: Box<dyn Fn() -> f64 + Send + Sync>,
    next_id: u64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct TimerSnapshot {
    pub id: String,
    pub label: String,
    pub remaining: f64,
}

impl IntegrationTimerStore {
    pub const MAXIMUM_TIMERS: usize = 8;

    pub fn new(now: impl Fn() -> f64 + Send + Sync + 'static) -> Self {
        Self {
            entries: std::collections::HashMap::new(),
            now: Box::new(now),
            next_id: 0,
        }
    }

    /// `start(seconds:label:)` — prunes expired first; a blank label reads
    /// "Timer".
    pub fn start(&mut self, seconds: f64, label: Option<&str>) -> String {
        self.prune();
        self.next_id += 1;
        let id = format!("mcp-timer-{}", self.next_id);
        let text = label
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .unwrap_or("Timer");
        self.entries
            .insert(id.clone(), (text.to_string(), (self.now)() + seconds));
        id
    }

    /// `stop(id:)` — true when an entry was actually removed.
    pub fn stop(&mut self, id: &str) -> bool {
        self.entries.remove(id).is_some()
    }

    /// `status` — unexpired snapshots, soonest deadline first, ≤ limit.
    pub fn status(&mut self, limit: usize) -> Vec<TimerSnapshot> {
        self.prune();
        let current = (self.now)();
        let mut snapshots: Vec<TimerSnapshot> = self
            .entries
            .iter()
            .map(|(id, (label, deadline))| TimerSnapshot {
                id: id.clone(),
                label: label.clone(),
                remaining: (deadline - current).max(0.0),
            })
            .collect();
        snapshots.sort_by(|a, b| {
            a.remaining
                .partial_cmp(&b.remaining)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        snapshots.truncate(limit);
        snapshots
    }

    fn prune(&mut self) {
        let current = (self.now)();
        self.entries.retain(|_, (_, deadline)| *deadline > current);
    }
}

// MARK: - MCPLoopbackListener

use std::io::{ErrorKind, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Mutex;
use std::thread::JoinHandle;

/// `MCPLoopbackListener` — a tiny loopback-only JSON-lines server. Binds
/// 127.0.0.1 on an ephemeral port with `SO_REUSEADDR`, accepts at most
/// `MAX_CLIENTS` concurrent connections, and serves one request per
/// connection: read to newline/EOF/`MAX_REQUEST_BYTES`, handler, reply + '\n'.
/// One line of request bytes in, one line of reply bytes out — the
/// `handler` both transports forward to `McpEngine::handle`.
pub type McpLineHandler = Arc<dyn Fn(&[u8]) -> Vec<u8> + Send + Sync>;

pub struct McpLoopbackListener {
    handler: McpLineHandler,
    state: Mutex<ListenerState>,
    running: Arc<AtomicBool>,
    clients: Arc<AtomicUsize>,
}

struct ListenerState {
    bound: Option<u16>,
    addr: Option<SocketAddr>,
    thread: Option<JoinHandle<()>>,
}

const MAX_CLIENTS: usize = 8;
const READ_CHUNK: usize = 4_096;

/// socket/bind/listen/getsockname via libc so `SO_REUSEADDR` is set exactly
/// like the Darwin original; the fd becomes a blocking `TcpListener`.
#[cfg(unix)]
fn bind_loopback_ephemeral() -> Option<(TcpListener, u16)> {
    use std::mem::{size_of, zeroed};
    use std::os::unix::io::FromRawFd;
    unsafe {
        let fd = libc::socket(libc::AF_INET, libc::SOCK_STREAM, 0);
        if fd < 0 {
            return None;
        }
        let one: libc::c_int = 1;
        libc::setsockopt(
            fd,
            libc::SOL_SOCKET,
            libc::SO_REUSEADDR,
            &one as *const _ as *const libc::c_void,
            size_of::<libc::c_int>() as libc::socklen_t,
        );
        let mut address: libc::sockaddr_in = zeroed();
        address.sin_family = libc::AF_INET as libc::sa_family_t;
        address.sin_addr = libc::in_addr {
            s_addr: libc::INADDR_LOOPBACK.to_be(),
        };
        address.sin_port = 0; // ephemeral
        let bound = libc::bind(
            fd,
            &address as *const _ as *const libc::sockaddr,
            size_of::<libc::sockaddr_in>() as libc::socklen_t,
        ) == 0;
        if !bound || libc::listen(fd, 16) != 0 {
            libc::close(fd);
            return None;
        }
        let mut actual: libc::sockaddr_in = zeroed();
        let mut length = size_of::<libc::sockaddr_in>() as libc::socklen_t;
        libc::getsockname(
            fd,
            &mut actual as *mut _ as *mut libc::sockaddr,
            &mut length,
        );
        Some((TcpListener::from_raw_fd(fd), u16::from_be(actual.sin_port)))
    }
}

#[cfg(not(unix))]
fn bind_loopback_ephemeral() -> Option<(TcpListener, u16)> {
    let listener = TcpListener::bind("127.0.0.1:0").ok()?;
    let port = listener.local_addr().ok()?.port();
    Some((listener, port))
}

/// `serve` — one blocking read loop per connection: accumulate until a
/// newline appears, the request passes `MAX_REQUEST_BYTES`, or the peer goes
/// away; EINTR retries. An empty request gets no reply.
fn serve_client(mut stream: TcpStream, handler: &McpLineHandler) {
    let mut request = Vec::new();
    let mut buffer = [0u8; READ_CHUNK];
    while request.len() <= MAX_REQUEST_BYTES {
        match stream.read(&mut buffer) {
            Ok(0) => break,
            Ok(n) => {
                request.extend_from_slice(&buffer[..n]);
                if request.contains(&b'\n') {
                    break;
                }
            }
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
    }
    if request.is_empty() {
        return;
    }
    if let Some(newline) = request.iter().position(|&b| b == b'\n') {
        request.truncate(newline);
    }
    let mut response = handler(&request);
    response.push(b'\n');
    // `write_all` retries Interrupted — the original's EINTR loop.
    let _ = stream.write_all(&response);
}

impl McpLoopbackListener {
    pub fn new(handler: McpLineHandler) -> Self {
        Self {
            handler,
            state: Mutex::new(ListenerState {
                bound: None,
                addr: None,
                thread: None,
            }),
            running: Arc::new(AtomicBool::new(false)),
            clients: Arc::new(AtomicUsize::new(0)),
        }
    }

    /// `start()` — idempotent; returns the already-bound port on a second
    /// call. Accept loop: blocking `accept` drained per connection; over the
    /// cap the client is closed at once, like the Darwin original.
    pub fn start(&self) -> Option<u16> {
        let mut state = self.state.lock().unwrap();
        if let Some(bound) = state.bound {
            return Some(bound);
        }
        let (listener, port) = bind_loopback_ephemeral()?;
        let addr = listener.local_addr().ok();
        self.running.store(true, Ordering::SeqCst);
        let running = self.running.clone();
        let clients = self.clients.clone();
        let handler = self.handler.clone();
        let thread = std::thread::Builder::new()
            .name("droppy.mcp.loopback".into())
            .spawn(move || loop {
                if !running.load(Ordering::SeqCst) {
                    break;
                }
                match listener.accept() {
                    Ok((stream, _)) => {
                        if !running.load(Ordering::SeqCst) {
                            break;
                        }
                        // CAS so the cap holds under racing accepts.
                        let mut current = clients.load(Ordering::SeqCst);
                        let admitted = loop {
                            if current >= MAX_CLIENTS {
                                break false;
                            }
                            match clients.compare_exchange_weak(
                                current,
                                current + 1,
                                Ordering::SeqCst,
                                Ordering::SeqCst,
                            ) {
                                Ok(_) => break true,
                                Err(c) => current = c,
                            }
                        };
                        if !admitted {
                            drop(stream);
                            continue;
                        }
                        let handler = handler.clone();
                        let clients = clients.clone();
                        std::thread::spawn(move || {
                            serve_client(stream, &handler);
                            clients.fetch_sub(1, Ordering::SeqCst);
                        });
                    }
                    Err(e) if e.kind() == ErrorKind::Interrupted => continue,
                    Err(_) => break,
                }
            })
            .ok()?;
        state.bound = Some(port);
        state.addr = addr;
        state.thread = Some(thread);
        Some(port)
    }

    /// `port()`
    pub fn port(&self) -> Option<u16> {
        self.state.lock().unwrap().bound
    }

    /// Live client count — the `clients` counter the cap enforces.
    pub fn client_count(&self) -> usize {
        self.clients.load(Ordering::SeqCst)
    }

    /// `stop()` — flags the accept loop off and pokes it with a throwaway
    /// connection so the blocking `accept` returns promptly; in-flight
    /// clients finish on their own threads, like the detached Tasks.
    pub fn stop(&self) {
        let (addr, thread) = {
            let mut state = self.state.lock().unwrap();
            if state.bound.is_none() {
                return;
            }
            self.running.store(false, Ordering::SeqCst);
            state.bound = None;
            (state.addr.take(), state.thread.take())
        };
        if let Some(addr) = addr {
            let _ = TcpStream::connect(addr);
        }
        if let Some(thread) = thread {
            let _ = thread.join();
        }
    }
}

impl Drop for McpLoopbackListener {
    fn drop(&mut self) {
        self.stop();
    }
}

// MARK: - MCPStdioTransport

/// `MCPStdioTransport` — newline-delimited JSON over a pair of descriptors,
/// for an MCP client that launches the app with pipes. Requests run
/// concurrently; every reply goes through one writer thread fed by a channel,
/// the `writeQueue` serial-dispatch equivalent, so two large replies can
/// never interleave bytes on the same pipe.
pub struct McpStdioTransport {
    active: Arc<AtomicBool>,
    stats: Arc<StdioStats>,
    /// Kept so the writer thread lives until the transport drops.
    sender: Option<std::sync::mpsc::Sender<Vec<u8>>>,
    reader: Option<JoinHandle<()>>,
    writer: Option<JoinHandle<()>>,
}

#[derive(Default)]
struct StdioStats {
    write_errors: AtomicUsize,
    writes_completed: AtomicUsize,
}

impl McpStdioTransport {
    /// `start()` — spawns the read loop on `input` and the single writer on
    /// `output`. Line accumulation matches the byte loop in Swift: a line
    /// crossing `MAX_REQUEST_BYTES` mid-way resets, and its tail still
    /// dispatches at the next newline.
    pub fn start<R, W>(input: R, output: W, handler: McpLineHandler) -> Self
    where
        R: Read + Send + 'static,
        W: Write + Send + 'static,
    {
        let stats = Arc::new(StdioStats::default());
        let (tx, rx) = std::sync::mpsc::channel::<Vec<u8>>();
        let writer_stats = stats.clone();
        let writer = std::thread::Builder::new()
            .name("droppy.mcp.stdio.write".into())
            .spawn(move || {
                let mut output = output;
                for reply in rx {
                    match output.write_all(&reply).and_then(|()| output.flush()) {
                        Ok(()) => {
                            writer_stats.writes_completed.fetch_add(1, Ordering::SeqCst);
                        }
                        Err(_) => {
                            writer_stats.write_errors.fetch_add(1, Ordering::SeqCst);
                        }
                    }
                }
            })
            .expect("mcp stdio writer thread");

        let active = Arc::new(AtomicBool::new(true));
        let read_active = active.clone();
        let read_tx = tx.clone();
        let reader = std::thread::Builder::new()
            .name("droppy.mcp.stdio".into())
            .spawn(move || {
                let mut input = input;
                let mut line = Vec::new();
                let mut buffer = [0u8; READ_CHUNK];
                while read_active.load(Ordering::SeqCst) {
                    match input.read(&mut buffer) {
                        Ok(0) => break,
                        Ok(n) => {
                            for &byte in &buffer[..n] {
                                if byte == b'\n' {
                                    let request = std::mem::take(&mut line);
                                    if !request.is_empty() {
                                        let handler = handler.clone();
                                        let reply_tx = read_tx.clone();
                                        std::thread::spawn(move || {
                                            let mut reply = handler(&request);
                                            reply.push(b'\n');
                                            let _ = reply_tx.send(reply);
                                        });
                                    }
                                } else {
                                    line.push(byte);
                                    if line.len() > MAX_REQUEST_BYTES {
                                        line.clear();
                                    }
                                }
                            }
                        }
                        Err(e) if e.kind() == ErrorKind::Interrupted => continue,
                        Err(_) => break,
                    }
                }
            })
            .expect("mcp stdio reader thread");

        Self {
            active,
            stats,
            sender: Some(tx),
            reader: Some(reader),
            writer: Some(writer),
        }
    }

    /// Attach to two already-open descriptors (0/1 for a pipe-launched
    /// client). Each fd is `dup(2)`'d so the originals are never closed.
    #[cfg(unix)]
    pub fn start_fds(
        read_fd: std::os::unix::io::RawFd,
        write_fd: std::os::unix::io::RawFd,
        handler: McpLineHandler,
    ) -> std::io::Result<Self> {
        use std::os::unix::io::FromRawFd;
        let (read_dup, write_dup) = unsafe { (libc::dup(read_fd), libc::dup(write_fd)) };
        if read_dup < 0 || write_dup < 0 {
            unsafe {
                if read_dup >= 0 {
                    libc::close(read_dup);
                }
                if write_dup >= 0 {
                    libc::close(write_dup);
                }
            }
            return Err(std::io::Error::last_os_error());
        }
        let (input, output) = unsafe {
            (
                std::fs::File::from_raw_fd(read_dup),
                std::fs::File::from_raw_fd(write_dup),
            )
        };
        Ok(Self::start(input, output, handler))
    }

    /// `stop()` — clears the flag only; a blocked read unwinds on the next
    /// byte or at EOF, exactly like the Swift flag.
    pub fn stop(&self) {
        self.active.store(false, Ordering::SeqCst);
    }

    /// `writeErrors` — replies that failed on the output descriptor.
    pub fn write_errors(&self) -> usize {
        self.stats.write_errors.load(Ordering::SeqCst)
    }

    /// `writesCompleted` — replies fully written.
    pub fn writes_completed(&self) -> usize {
        self.stats.writes_completed.load(Ordering::SeqCst)
    }

    /// Waits for the read loop to finish (EOF or `stop`), then for the
    /// writer to drain the channel. Tests call this to make the reply
    /// counters deterministic; the app never needs it.
    pub fn join(&mut self) {
        if let Some(reader) = self.reader.take() {
            let _ = reader.join();
        }
        // Dropping our clone lets the writer exit once request threads drain.
        self.sender.take();
        if let Some(writer) = self.writer.take() {
            let _ = writer.join();
        }
    }
}

// MARK: - MCPApprovalController

/// `MCPApprovalController` — the one-shot approval gate behind the floating
/// card. `ask` denies whatever is pending before installing the new request
/// (a replaced caller is never left waiting); `finish` fires the stored
/// completion once. The panel itself stays an AppKit seam — this is the
/// testable contract underneath it.
/// The `(Bool) -> Void` completion a pending approval waits on.
type ApprovalAnswer = Box<dyn FnOnce(bool) + Send + 'static>;

#[derive(Default)]
pub struct McpApprovalGate {
    pending: Option<(String, ApprovalAnswer)>,
}

impl McpApprovalGate {
    pub fn new() -> Self {
        Self::default()
    }

    /// `ask(_:completion:)` — `finish(false)` runs first, so a second
    /// request always denies the one it replaces.
    pub fn ask(
        &mut self,
        description: impl Into<String>,
        completion: impl FnOnce(bool) + Send + 'static,
    ) {
        self.finish(false);
        self.pending = Some((description.into(), Box::new(completion)));
    }

    /// `finish(_:)` — clears the card and the pending request, then answers.
    pub fn finish(&mut self, allowed: bool) {
        if let Some((_, completion)) = self.pending.take() {
            completion(allowed);
        }
    }

    /// The description showing in the card, if a request is waiting.
    pub fn pending(&self) -> Option<&str> {
        self.pending.as_ref().map(|(d, _)| d.as_str())
    }
}

// MARK: - MCPServer

/// `MCPServer` — the opt-in local server: loopback port + per-launch token +
/// the engine. `enabled` is the `settings.integrations.mcpEnabled` seam;
/// `provider` is shared with every engine `run()` builds.
pub struct McpServer<P: McpToolProvider + Send + Sync + 'static> {
    provider: Arc<P>,
    enabled: Arc<dyn Fn() -> bool + Send + Sync>,
    approval: Option<Arc<dyn Fn() -> bool + Send + Sync>>,
    engine: Option<Arc<McpEngine<Arc<P>>>>,
    listener: Option<McpLoopbackListener>,
    stdio: Option<McpStdioTransport>,
    token: Option<String>,
    port: Option<u16>,
    is_running: bool,
    is_stdio_session: bool,
    status_message: Option<String>,
}

impl<P: McpToolProvider + Send + Sync + 'static> McpServer<P> {
    pub fn new(provider: P, enabled: impl Fn() -> bool + Send + Sync + 'static) -> Self {
        Self {
            provider: Arc::new(provider),
            enabled: Arc::new(enabled),
            approval: None,
            engine: None,
            listener: None,
            stdio: None,
            token: None,
            port: None,
            is_running: false,
            is_stdio_session: false,
            status_message: None,
        }
    }

    /// `onWriteApproval` — installed on every engine a `run()` builds.
    pub fn set_write_approval(&mut self, callback: Option<Arc<dyn Fn() -> bool + Send + Sync>>) {
        self.approval = callback;
    }

    pub fn is_running(&self) -> bool {
        self.is_running
    }
    pub fn is_stdio_session(&self) -> bool {
        self.is_stdio_session
    }
    pub fn token(&self) -> Option<&str> {
        self.token.as_deref()
    }
    pub fn port(&self) -> Option<u16> {
        self.port
    }
    pub fn status_message(&self) -> Option<&str> {
        self.status_message.as_deref()
    }
    /// The live engine — tests reach `provider()` through it.
    pub fn engine(&self) -> Option<&Arc<McpEngine<Arc<P>>>> {
        self.engine.as_ref()
    }

    /// `startIfEnabled()` — launch + pane both call this.
    pub fn start_if_enabled(&mut self) {
        if (self.enabled)() {
            self.start();
        }
    }

    /// `start()` — refused while the Settings switch is off.
    pub fn start(&mut self) -> bool {
        if !(self.enabled)() {
            self.status_message = Some("The local MCP server is switched off.".into());
            return false;
        }
        self.run()
    }

    /// `run()` — fresh token + engine + loopback bind on every call.
    fn run(&mut self) -> bool {
        if self.is_running {
            return true;
        }
        let token = make_token();
        let mut engine = McpEngine::new(&token, self.provider.clone());
        engine.on_write_approval = self.approval.clone();
        let engine = Arc::new(engine);
        let bound_engine = engine.clone();
        let listener = McpLoopbackListener::new(Arc::new(move |data| bound_engine.handle(data)));
        let port = listener.start();

        self.engine = Some(engine);
        self.listener = Some(listener);
        self.token = Some(token);
        self.port = port;
        self.is_running = true;
        match port {
            Some(p) => {
                self.status_message = Some(format!("Listening on 127.0.0.1:{p}."));
            }
            None => {
                self.status_message = Some("Could not open a loopback port.".into());
                self.stop();
            }
        }
        port.is_some()
    }

    /// `stop()` — `statusMessage` deliberately survives, like the original.
    pub fn stop(&mut self) {
        if let Some(stdio) = &self.stdio {
            stdio.stop();
        }
        if let Some(listener) = &self.listener {
            listener.stop();
        }
        self.stdio = None;
        self.listener = None;
        self.engine = None;
        self.token = None;
        self.port = None;
        self.is_running = false;
        self.is_stdio_session = false;
    }

    /// `stdioRequested(arguments:environment:)` — the launch-time opt-in.
    pub fn stdio_requested(
        arguments: &[String],
        environment: &std::collections::HashMap<String, String>,
    ) -> bool {
        arguments.iter().any(|a| a == "--mcp-stdio")
            || environment.get("DROPPY_MCP_STDIO").map(String::as_str) == Some("1")
    }

    /// `shouldStopOnPaneAppear` — an appearing pane only stops the server
    /// when the switch is off AND no stdio client owns the session.
    pub fn should_stop_on_pane_appear(enabled: bool, has_stdio_session: bool) -> bool {
        !enabled && !has_stdio_session
    }

    /// `startStdioSession` — its own opt-in: `run()` bypasses the Settings
    /// switch, so a pipe-launched client works with the server off.
    pub fn start_stdio_session<R, W>(&mut self, input: R, output: W) -> bool
    where
        R: Read + Send + 'static,
        W: Write + Send + 'static,
    {
        if !self.run() {
            return false;
        }
        let started = self.start_stdio(input, output);
        self.is_stdio_session = started;
        started
    }

    /// `startStdio` — attaches a stdio transport to the running engine.
    pub fn start_stdio<R, W>(&mut self, input: R, output: W) -> bool
    where
        R: Read + Send + 'static,
        W: Write + Send + 'static,
    {
        if !self.is_running {
            return false;
        }
        let Some(engine) = self.engine.clone() else {
            return false;
        };
        self.stdio = Some(McpStdioTransport::start(
            input,
            output,
            Arc::new(move |data| engine.handle(data)),
        ));
        true
    }
}

/// `makeToken` — 64 lowercase hex chars from the kernel CSPRNG. The fallback
/// keeps the "still per-launch, never persisted" contract if the device
/// read ever fails.
pub fn make_token() -> String {
    use std::io::Read as _;
    let mut bytes = [0u8; 32];
    let filled = std::fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut bytes))
        .is_ok();
    if filled {
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    } else {
        format!("{}{}", pseudo_uuid(), pseudo_uuid())
    }
}

/// Fallback entropy for `make_token` — time + pid + counter, uuid-shaped.
fn pseudo_uuid() -> String {
    use std::time::{SystemTime, UNIX_EPOCH};
    static COUNTER: AtomicUsize = AtomicUsize::new(0);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let mut x = nanos
        ^ ((std::process::id() as u128) << 64)
        ^ ((COUNTER.fetch_add(1, Ordering::SeqCst) as u128) << 32)
        ^ 0x9e3779b97f4a7c15;
    // Split-mix so sequential calls differ visibly.
    x = x.wrapping_mul(0x9fb21c651e98df25).rotate_left(31) ^ x;
    format!(
        "{:08x}-{:04x}-{:04x}-{:04x}-{:012x}",
        (x >> 96) as u32,
        (x >> 80) as u16,
        (x >> 64) as u16,
        (x >> 48) as u16,
        x as u64 & 0xffffffffffff
    )
}
