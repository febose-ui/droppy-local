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
    calls: std::cell::RefCell<Vec<String>>,
}

impl McpToolProvider for FakeProvider {
    fn perform(&self, name: &str, _args: &Map<String, Value>) -> Result<Value, String> {
        self.calls.borrow_mut().push(name.to_string());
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
    assert_eq!(*engine.provider().calls.borrow(), ["timer.status"]);
}

#[test]
fn denied_approval_prevents_the_write() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(Box::new(|| false)));
    let reply = call(
        &engine,
        "tray.add",
        json!({ "paths": ["/tmp/a"] }),
        "secret",
    );
    assert_eq!(reply["result"]["isError"], true);
    assert!(engine.provider().calls.borrow().is_empty());
}

#[test]
fn approved_write_runs() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(Box::new(|| true)));
    let reply = call(&engine, "timer.start", json!({ "seconds": 60 }), "secret");
    assert_eq!(reply["result"]["isError"], false);
    assert_eq!(*engine.provider().calls.borrow(), ["timer.start"]);
}

#[test]
fn wrong_token_is_rejected_before_any_tool_runs() {
    let mut engine = McpEngine::new(
        "secret",
        FakeProvider {
            calls: vec![].into(),
        },
    );
    engine.configure_approval(Some(Box::new(|| true)));
    let reply = call(&engine, "timer.start", json!({ "seconds": 60 }), "wrong");
    assert_eq!(reply["error"]["code"], json!(-32_001));
    assert!(engine.provider().calls.borrow().is_empty());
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
