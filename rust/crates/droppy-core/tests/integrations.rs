//! `MCPProtocol`/`MCPEngine`/`MCPArguments`/`IntegrationTimerStore` +
//! `L10n` fixtures — mirrors `IntegrationsTests` and the catalog
//! completeness contract (1,526 keys, zero missing pt-PT).

use droppy_core::l10n::*;
use droppy_core::mcp::*;
use serde_json::{json, Map, Value};

fn request(method: &str, token: Option<&str>, id: i64, params: Option<Value>) -> Vec<u8> {
    let mut o = json!({ "jsonrpc": "2.0", "id": id, "method": method });
    if let Some(t) = token {
        o["token"] = json!(t);
    }
    if let Some(p) = params {
        o["params"] = p;
    }
    serde_json::to_vec(&o).unwrap()
}

#[test]
fn request_parsing_accepts_valid_requests() {
    let r = decode_request(&request("tools/list", Some("token"), 7, None)).unwrap();
    assert_eq!(r.id, 7);
    assert_eq!(r.method, "tools/list");
    assert_eq!(r.token, "token");
    assert!(r.params.is_empty());

    let mut params = Map::new();
    params.insert("name".into(), json!("tray.add"));
    params.insert("arguments".into(), json!({ "paths": ["/tmp/a"] }));
    let (name, args) = parse_tool_call(&params).unwrap();
    assert_eq!(name, "tray.add");
    assert_eq!(args["paths"], json!(["/tmp/a"]));
}

#[test]
fn request_parsing_rejects_malformed_input() {
    let too_large = vec![0x20u8; MAX_REQUEST_BYTES + 1];
    assert_eq!(decode_request(&too_large), Err(ProtocolError::TooLarge));
    assert_eq!(
        decode_request(b"not json"),
        Err(ProtocolError::MalformedJson)
    );
    assert_eq!(decode_request(b"[1,2]"), Err(ProtocolError::NotObject));

    let bad_version = serde_json::to_vec(&json!({
        "jsonrpc": "1.0", "id": 1, "method": "tools/list", "token": "t" }))
    .unwrap();
    assert_eq!(
        decode_request(&bad_version),
        Err(ProtocolError::InvalidVersion)
    );

    let bad_method = request("tools/delete", Some("t"), 1, None);
    assert_eq!(
        decode_request(&bad_method),
        Err(ProtocolError::InvalidMethod)
    );

    let no_token = request("tools/list", None, 1, None);
    assert_eq!(decode_request(&no_token), Err(ProtocolError::MissingToken));

    let mut extra_req: Map<String, Value> =
        serde_json::from_slice(&request("tools/list", Some("t"), 1, None)).unwrap();
    extra_req.insert("extra".into(), json!(true));
    assert_eq!(
        decode_request(&serde_json::to_vec(&extra_req).unwrap()),
        Err(ProtocolError::UnexpectedTopLevelKey("extra".into()))
    );

    let mut params = Map::new();
    params.insert("name".into(), json!(""));
    assert_eq!(
        parse_tool_call(&params),
        Err(ProtocolError::InvalidParams(
            "name must be a non-empty string".into()
        ))
    );
    params.insert("name".into(), json!("x"));
    params.insert("arguments".into(), json!("bad"));
    assert_eq!(
        parse_tool_call(&params),
        Err(ProtocolError::InvalidParams(
            "arguments must be an object".into()
        ))
    );
}

#[test]
fn argument_validation_rejects_unsafe_values() {
    let args = |v: Value| {
        let mut m = Map::new();
        m.insert("paths".into(), v);
        m
    };
    assert!(args::paths("paths", &args(json!(["relative/path"])), 16).is_err());
    assert!(args::paths("paths", &args(json!(["/tmp/a\0"])), 16).is_err());
    assert_eq!(
        args::paths("paths", &args(json!(["/tmp/a"])), 16).unwrap(),
        ["/tmp/a"]
    );

    let secs = |v: Value| {
        let mut m = Map::new();
        m.insert("seconds".into(), v);
        m
    };
    assert!(args::seconds(&secs(json!(0))).is_err());
    assert!(args::seconds(&secs(json!(86_401))).is_err());
    assert_eq!(args::seconds(&secs(json!(90))).unwrap(), 90.0);
    assert_eq!(args::seconds(&secs(json!(1.5))).unwrap(), 1.5);
    assert!(args::string("id", &Map::new(), 200).is_err());
}

#[test]
fn constant_time_token_comparison() {
    assert!(constant_time_equal("secret", "secret"));
    assert!(!constant_time_equal("secret", "secreT"));
    assert!(!constant_time_equal("secret", "secret-extra"));
    assert!(!constant_time_equal("", "x"));
}

#[test]
fn tool_registry_separates_reads_from_writes() {
    let all = tools();
    let names: std::collections::HashSet<_> = all.iter().map(|t| t.name).collect();
    assert_eq!(names.len(), all.len());
    let writes: std::collections::HashSet<_> = all
        .iter()
        .filter(|t| !t.read_only)
        .map(|t| t.name)
        .collect();
    assert_eq!(
        writes,
        ["tray.add", "clipboard.copy", "timer.start", "timer.stop"]
            .into_iter()
            .collect()
    );
    let listed = list_payload();
    let tools_list = &listed["structuredContent"]["tools"];
    assert_eq!(tools_list.as_array().unwrap().len(), all.len());
}

struct FakeProvider {
    calls: std::sync::Mutex<Vec<String>>,
}

impl McpToolProvider for FakeProvider {
    fn perform(&self, name: &str, _args: &Map<String, Value>) -> Result<Value, String> {
        self.calls.lock().unwrap().push(name.to_string());
        Ok(result_text(&format!("ran {name}")))
    }
}

fn call(engine: &McpEngine<FakeProvider>, name: &str, arguments: Value, token: &str) -> Value {
    let data = request(
        "tools/call",
        Some(token),
        1,
        Some(json!({ "name": name, "arguments": arguments })),
    );
    let reply = engine.handle(&data);
    serde_json::from_slice::<Value>(&reply).unwrap()
}

#[test]
fn read_tools_work_without_any_approval_callback() {
    let engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    let reply = call(&engine, "timer.status", json!({}), "secret");
    assert_eq!(reply["result"]["isError"], false);
    assert_eq!(*engine.provider().calls.lock().unwrap(), ["timer.status"]);
}

#[test]
fn denied_approval_prevents_the_write() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(std::sync::Arc::new(|| false)));
    let reply = call(
        &engine,
        "tray.add",
        json!({ "paths": ["/tmp/a"] }),
        "secret",
    );
    assert_eq!(reply["result"]["isError"], true);
    assert!(engine.provider().calls.lock().unwrap().is_empty());
}

#[test]
fn approved_write_runs() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(std::sync::Arc::new(|| true)));
    let reply = call(&engine, "timer.start", json!({ "seconds": 60 }), "secret");
    assert_eq!(reply["result"]["isError"], false);
    assert_eq!(*engine.provider().calls.lock().unwrap(), ["timer.start"]);
}

#[test]
fn wrong_token_is_rejected_before_any_tool_runs() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(std::sync::Arc::new(|| true)));
    let reply = call(&engine, "timer.start", json!({ "seconds": 60 }), "wrong");
    assert_eq!(reply["error"]["code"], json!(-32_001));
    assert!(engine.provider().calls.lock().unwrap().is_empty());
}

#[test]
fn initialize_reports_local_server_only() {
    let engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    let reply = engine.handle(&request("initialize", Some("secret"), 1, None));
    let object: Value = serde_json::from_slice(&reply).unwrap();
    assert_eq!(object["result"]["protocolVersion"], json!("2024-11-05"));
    assert_eq!(
        object["result"]["serverInfo"]["name"],
        json!("droppy-local")
    );
}

#[test]
fn mcp_server_is_disabled_by_default() {
    assert!(!is_mcp_enabled(|_| None));
    assert!(!is_mcp_enabled(|_| Some(false)));
    assert!(is_mcp_enabled(|_| Some(true)));
    assert_eq!(MCP_ENABLED_KEY, "settings.integrations.mcpEnabled");
}

#[test]
fn timer_store_counts_down_and_rejects_expiry() {
    let now = std::sync::Arc::new(std::sync::RwLock::new(1_000.0_f64));
    let clock = now.clone();
    let mut store = IntegrationTimerStore::new(move || *clock.read().unwrap());
    let id = store.start(60.0, Some("  tea  "));
    let blank = store.start(30.0, Some("   "));
    let snaps = store.status(8);
    assert_eq!(snaps.len(), 2);
    assert_eq!(snaps[0].id, blank, "soonest first");
    assert_eq!(snaps[0].label, "Timer", "blank label defaults");
    assert_eq!(snaps[1].label, "tea", "label trimmed");
    assert_eq!(snaps[1].remaining, 60.0);

    *now.write().unwrap() = 1_045.0;
    let remaining = store.status(8);
    assert_eq!(remaining.len(), 1, "the 30s timer expired at 45s");
    assert_eq!(remaining[0].remaining, 15.0);
    assert!(store.stop(&id));
    assert!(!store.stop(&id), "second stop reports false");
    assert_eq!(store.status(8).len(), 0);
}

#[test]
fn service_configuration_constants_match() {
    assert_eq!(URL_SCHEME, "droppy-local");
    assert_eq!(SERVICE_PORT_NAME, "DroppyLocalService");
    assert_eq!(SERVICE_MESSAGE, "addFilesToDroppyTray:");
    assert_eq!(SERVICE_MENU_ITEM, "Send to Droppy Local Basket");
    assert_eq!(FILE_URL_TYPE, "public.file-url");
}

// MARK: - L10n

#[test]
fn locale_resolution_order() {
    assert_eq!(resolve_locale(Some("pt_PT"), None, &[]), "pt-PT");
    assert_eq!(
        resolve_locale(None, Some(&["pt".to_string()]), &["en".to_string()]),
        "pt-PT"
    );
    assert_eq!(resolve_locale(None, None, &["pt-PT".to_string()]), "pt-PT");
    assert_eq!(resolve_locale(None, None, &[]), "en");
    assert_eq!(resolve_locale(Some("fr"), None, &[]), "fr");
}

#[test]
fn lookup_falls_back_to_en_never_blank() {
    let catalog = Catalog::from_xcstrings(
        r#"{"strings":{
            "Hello": {"localizations": {
                "en": {"stringUnit": {"value": "Hello"}},
                "pt-PT": {"stringUnit": {"value": "Olá"}}}},
            "Untranslated": {"localizations": {
                "en": {"stringUnit": {"value": "Untranslated"}}}},
            "PtOnly": {"localizations": {
                "pt": {"stringUnit": {"value": "Só"}}}},
            "Empty": {"localizations": {
                "en": {"stringUnit": {"value": ""}}}}
        }}"#,
    );
    assert_eq!(catalog.s("Hello", "pt-PT"), "Olá");
    assert_eq!(catalog.s("Hello", "en"), "Hello");
    assert_eq!(
        catalog.s("Untranslated", "pt-PT"),
        "Untranslated",
        "falls back en"
    );
    assert_eq!(catalog.s("PtOnly", "pt-PT"), "Só", "pt satisfies pt-PT");
    assert_eq!(catalog.s("Missing", "en"), "Missing", "key returns itself");
    assert_eq!(
        catalog.s("Empty", "en"),
        "Empty",
        "empty en falls back to key"
    );
}

/// The shipped catalog contract: 1,526 keys, every one localised pt-PT.
#[test]
fn shipped_catalog_is_complete_for_pt_pt() {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../..")
        .join("Sources/DroppyApp/Resources/Localizable.xcstrings");
    let text = std::fs::read_to_string(&path)
        .unwrap_or_else(|_| panic!("catalog missing at {}", path.display()));
    let catalog = Catalog::from_xcstrings(&text);
    assert!(
        catalog.len() >= 1_526,
        "expected ≥1,526 keys, got {}",
        catalog.len()
    );
    let mut missing = Vec::new();
    for key in catalog.keys() {
        let locales = catalog.locales(key);
        if !locales.contains(&"pt-PT") {
            missing.push(key.clone());
        }
    }
    assert!(
        missing.is_empty(),
        "{} keys missing pt-PT: {:?}",
        missing.len(),
        &missing[..missing.len().min(5)]
    );
}

// MARK: - MCPLoopbackListener / MCPStdioTransport / MCPServer

use std::io::{Read, Write};
use std::net::TcpStream;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

fn wait_until(deadline_ms: u64, mut condition: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_millis(deadline_ms);
    while Instant::now() < deadline {
        if condition() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    condition()
}

/// Connect, send raw bytes, half-close, read the reply line.
fn exchange(port: u16, bytes: &[u8]) -> Vec<u8> {
    let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    stream.write_all(bytes).unwrap();
    stream.shutdown(std::net::Shutdown::Write).unwrap();
    let mut reply = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        match stream.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => {
                reply.extend_from_slice(&buf[..n]);
                if reply.contains(&b'\n') {
                    break;
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => panic!("read failed: {e}"),
        }
    }
    reply
}

type LineHandler = Arc<dyn Fn(&[u8]) -> Vec<u8> + Send + Sync>;

fn live_engine(token: &str) -> LineHandler {
    let engine = Arc::new(McpEngine::new(
        token,
        FakeProvider {
            calls: vec![].into(),
        },
    ));
    Arc::new(move |data| engine.handle(data))
}

#[test]
fn listener_binds_loopback_ephemeral_and_start_is_idempotent() {
    let listener = McpLoopbackListener::new(Arc::new(|_| b"{}".to_vec()));
    let port = listener.start().expect("binds");
    assert!(port > 0);
    assert_eq!(listener.port(), Some(port));
    assert_eq!(listener.start(), Some(port), "second start keeps the port");
    listener.stop();
    assert_eq!(listener.port(), None);
    assert_ne!(listener.start(), Some(0));
}

#[test]
fn listener_serves_one_request_then_closes() {
    let listener = McpLoopbackListener::new(live_engine("secret"));
    let port = listener.start().unwrap();

    let reply = exchange(port, &request("initialize", Some("secret"), 1, None));
    let line_end = reply.iter().position(|&b| b == b'\n').unwrap();
    let object: Value = serde_json::from_slice(&reply[..line_end]).unwrap();
    assert_eq!(
        object["result"]["serverInfo"]["name"],
        json!("droppy-local")
    );

    // The second request on the same connection is never read — one per.
    let mut stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    let first = request("initialize", Some("secret"), 2, None);
    let second = request("initialize", Some("secret"), 3, None);
    let mut both = first.clone();
    both.push(b'\n');
    both.extend_from_slice(&second);
    both.push(b'\n');
    stream.write_all(&both).unwrap();
    let mut reply = Vec::new();
    stream.read_to_end(&mut reply).unwrap();
    let lines: Vec<_> = reply
        .split(|&b| b == b'\n')
        .filter(|l| !l.is_empty())
        .collect();
    assert_eq!(lines.len(), 1, "one request per connection");
    let object: Value = serde_json::from_slice(lines[0]).unwrap();
    assert_eq!(object["id"], json!(2), "the first line answered");
}

#[test]
fn listener_wrong_token_and_oversize_get_error_replies() {
    let listener = McpLoopbackListener::new(live_engine("secret"));
    let port = listener.start().unwrap();

    let reply = exchange(port, &request("tools/list", Some("wrong"), 9, None));
    let object: Value = serde_json::from_slice(&reply[..reply.len() - 1]).unwrap();
    assert_eq!(object["error"]["code"], json!(-32_001));

    // >64KiB with no newline is still answered — as a TooLarge error.
    let mut oversized = vec![b' '; MAX_REQUEST_BYTES + 8];
    oversized.extend_from_slice(b"\n");
    let reply = exchange(port, &oversized);
    let object: Value = serde_json::from_slice(&reply[..reply.len() - 1]).unwrap();
    assert_eq!(object["error"]["message"], json!("Request is too large."));
}

#[test]
fn listener_closes_clients_beyond_the_cap() {
    let listener = McpLoopbackListener::new(Arc::new(|_| b"{}".to_vec()));
    let port = listener.start().unwrap();

    // Hold the cap's worth of half-open connections — serve blocks in read.
    let held: Vec<TcpStream> = (0..8)
        .map(|_| TcpStream::connect(("127.0.0.1", port)).unwrap())
        .collect();
    assert!(
        wait_until(3_000, || listener.client_count() == 8),
        "all eight admitted"
    );

    // The ninth is accepted by the kernel then closed at once — EOF, no reply.
    let mut extra = TcpStream::connect(("127.0.0.1", port)).unwrap();
    extra
        .set_read_timeout(Some(Duration::from_secs(3)))
        .unwrap();
    let mut buf = [0u8; 16];
    let n = extra.read(&mut buf).unwrap();
    assert_eq!(n, 0, "over-cap client is closed without a reply");
    assert_eq!(listener.client_count(), 8);

    drop(held);
    assert!(
        wait_until(3_000, || listener.client_count() == 0),
        "released clients decrement"
    );
    let reply = exchange(port, &request("initialize", Some("t"), 1, None));
    assert!(!reply.is_empty(), "a freed slot serves again");
}

#[test]
fn stdio_transport_answers_each_line_once() {
    let input = {
        let mut bytes = request("initialize", Some("secret"), 1, None);
        bytes.push(b'\n');
        bytes.extend_from_slice(&request("tools/list", Some("secret"), 2, None));
        bytes.push(b'\n');
        bytes
    };
    let output = SharedBuf::default();
    let mut transport = McpStdioTransport::start(
        std::io::Cursor::new(input),
        output.clone(),
        live_engine("secret"),
    );
    transport.join();

    assert_eq!(transport.writes_completed(), 2);
    assert_eq!(transport.write_errors(), 0);
    let raw = output.contents();
    let lines: Vec<&[u8]> = raw
        .split(|&b| b == b'\n')
        .filter(|l| !l.is_empty())
        .collect();
    assert_eq!(lines.len(), 2);
    let mut ids: Vec<i64> = lines
        .iter()
        .map(|l| {
            serde_json::from_slice::<Value>(l).unwrap()["id"]
                .as_i64()
                .unwrap()
        })
        .collect();
    ids.sort();
    assert_eq!(ids, [1, 2], "both requests answered exactly once");
}

#[test]
fn stdio_transport_oversized_tail_dispatches_and_write_failures_count() {
    // A line crossing the cap resets; its tail still dispatches at the newline
    // — the Swift quirk, pinned so it can't drift.
    let mut input = vec![b'a'; MAX_REQUEST_BYTES + 16];
    input.push(b'\n');
    let output = SharedBuf::default();
    let mut transport = McpStdioTransport::start(
        std::io::Cursor::new(input),
        output.clone(),
        live_engine("s"),
    );
    transport.join();
    let raw = output.contents();
    assert_eq!(transport.writes_completed(), 1);
    let object: Value = serde_json::from_slice(&raw[..raw.len() - 1]).unwrap();
    assert_eq!(
        object["error"]["message"],
        json!("Request is not a JSON object."),
        "the leftover tail is not valid JSON"
    );

    // Write failures are counted, not silent.
    let mut transport = McpStdioTransport::start(
        std::io::Cursor::new({
            let mut b = request("initialize", Some("s"), 1, None);
            b.push(b'\n');
            b
        }),
        FailingWriter,
        live_engine("s"),
    );
    transport.join();
    assert_eq!(transport.write_errors(), 1);
    assert_eq!(transport.writes_completed(), 0);
}

#[derive(Clone, Default)]
struct SharedBuf(Arc<Mutex<Vec<u8>>>);

impl SharedBuf {
    fn contents(&self) -> Vec<u8> {
        self.0.lock().unwrap().clone()
    }
}

impl Write for SharedBuf {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend_from_slice(buf);
        Ok(buf.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

struct FailingWriter;

impl Write for FailingWriter {
    fn write(&mut self, _buf: &[u8]) -> std::io::Result<usize> {
        Err(std::io::Error::new(
            std::io::ErrorKind::BrokenPipe,
            "closed",
        ))
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Err(std::io::Error::new(
            std::io::ErrorKind::BrokenPipe,
            "closed",
        ))
    }
}

// MARK: - MCPApprovalController

#[test]
fn approval_gate_denies_a_replaced_request_and_fires_once() {
    let decisions = Arc::new(Mutex::new(Vec::<bool>::new()));
    let mut gate = McpApprovalGate::new();

    let d = decisions.clone();
    gate.ask("first", move |allowed| d.lock().unwrap().push(allowed));
    assert_eq!(gate.pending(), Some("first"));

    // A second request denies the first before installing itself.
    let d = decisions.clone();
    gate.ask("second", move |allowed| d.lock().unwrap().push(allowed));
    assert_eq!(*decisions.lock().unwrap(), [false]);
    assert_eq!(gate.pending(), Some("second"));

    gate.finish(true);
    assert_eq!(*decisions.lock().unwrap(), [false, true]);
    assert_eq!(gate.pending(), None);

    // A second finish is a no-op — the completion fired exactly once.
    gate.finish(false);
    assert_eq!(decisions.lock().unwrap().len(), 2);
}

// MARK: - MCPServer

#[test]
fn server_start_gates_on_the_switch_and_reports_status() {
    let enabled = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let flag = enabled.clone();
    let mut server = McpServer::new(
        FakeProvider {
            calls: vec![].into(),
        },
        move || flag.load(Ordering::SeqCst),
    );

    assert!(!server.start());
    assert_eq!(
        server.status_message(),
        Some("The local MCP server is switched off.")
    );
    assert!(!server.is_running());
    server.start_if_enabled();
    assert!(!server.is_running());

    enabled.store(true, Ordering::SeqCst);
    assert!(server.start(), "binds an ephemeral loopback port");
    let port = server.port().unwrap();
    let token = server.token().unwrap().to_string();
    assert_eq!(token.len(), 64, "32 bytes rendered hex");
    assert!(token
        .chars()
        .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()));
    assert_eq!(
        server.status_message(),
        Some(format!("Listening on 127.0.0.1:{port}.").as_str())
    );

    // End to end: real socket, real engine.
    let reply = exchange(port, &request("tools/list", Some(&token), 1, None));
    let object: Value = serde_json::from_slice(&reply[..reply.len() - 1]).unwrap();
    assert_eq!(object["result"]["isError"], json!(false));
    let reply = exchange(port, &request("tools/list", Some("nope"), 2, None));
    let object: Value = serde_json::from_slice(&reply[..reply.len() - 1]).unwrap();
    assert_eq!(object["error"]["code"], json!(-32_001));

    // Restart: new token, fresh bind.
    server.stop();
    assert!(!server.is_running());
    assert_eq!(server.token(), None);
    assert_eq!(server.port(), None);
    assert!(server.start());
    assert_ne!(server.token().unwrap(), token, "a fresh token per run");
}

#[test]
fn stdio_session_is_its_own_opt_in() {
    // The Settings switch stays off — an explicit stdio launch still runs.
    let mut server = McpServer::new(
        FakeProvider {
            calls: vec![].into(),
        },
        || false,
    );
    let output = SharedBuf::default();
    let input = std::io::Cursor::new({
        let mut b = request("initialize", Some("unused"), 1, None);
        b.push(b'\n');
        b
    });
    // The session runs, but requests still need the launch token.
    assert!(server.start_stdio_session(input, output.clone()));
    assert!(server.is_stdio_session());
    assert!(server.is_running());
    assert!(wait_until(2_000, || !output.contents().is_empty()));
    let raw = output.contents();
    let object: Value = serde_json::from_slice(&raw[..raw.len() - 1]).unwrap();
    assert_eq!(
        object["error"]["code"],
        json!(-32_001),
        "unknown token denied"
    );

    server.stop();
    assert!(!server.is_stdio_session());
    // Pane-appear semantics: a live stdio session is never torn down by the pane.
    assert!(!McpServer::<FakeProvider>::should_stop_on_pane_appear(
        false, true
    ));
    assert!(McpServer::<FakeProvider>::should_stop_on_pane_appear(
        false, false
    ));
    assert!(!McpServer::<FakeProvider>::should_stop_on_pane_appear(
        true, false
    ));
}

#[test]
fn stdio_requested_matches_argv_and_environment() {
    let env = |pairs: &[(&str, &str)]| {
        pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect::<std::collections::HashMap<_, _>>()
    };
    let argv = |items: &[&str]| items.iter().map(|s| s.to_string()).collect::<Vec<_>>();

    assert!(McpServer::<FakeProvider>::stdio_requested(
        &argv(&["droppy", "--mcp-stdio"]),
        &env(&[])
    ));
    assert!(McpServer::<FakeProvider>::stdio_requested(
        &argv(&["droppy"]),
        &env(&[("DROPPY_MCP_STDIO", "1")])
    ));
    assert!(!McpServer::<FakeProvider>::stdio_requested(
        &argv(&["droppy"]),
        &env(&[("DROPPY_MCP_STDIO", "0")])
    ));
    assert!(!McpServer::<FakeProvider>::stdio_requested(
        &argv(&["droppy"]),
        &env(&[])
    ));
    // start_stdio refuses before the engine is running.
    let mut server = McpServer::new(
        FakeProvider {
            calls: vec![].into(),
        },
        || false,
    );
    assert!(!server.start_stdio(std::io::Cursor::new(Vec::new()), SharedBuf::default()));
}

#[test]
fn make_token_is_hex_and_unique_per_call() {
    let a = make_token();
    let b = make_token();
    assert_eq!(a.len(), 64);
    assert!(a.chars().all(|c| c.is_ascii_hexdigit()));
    assert_ne!(a, b, "per-launch tokens differ");
}
