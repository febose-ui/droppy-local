//! `MCPProtocol` + `MCPEngine` + `MCPToolRegistry` + `MCPArguments` — the
//! loopback MCP server's transport-independent core. Sockets, the approval
//! card and the services behind each tool stay seams; framing, validation
//! and dispatch are 1:1 with the Swift.

use serde_json::{json, Map, Value};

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

/// Transport-independent request handling. `on_write_approval` is the
/// notch's one-shot approval gate: absent or false ⇒ the write is refused.
pub struct McpEngine<P: McpToolProvider> {
    token: String,
    provider: P,
    pub on_write_approval: Option<Box<dyn Fn() -> bool + Send + Sync>>,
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

    pub fn configure_approval(&mut self, callback: Option<Box<dyn Fn() -> bool + Send + Sync>>) {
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
