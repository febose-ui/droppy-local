use droppy_core::secrets::*;

#[test]
fn redact_keeps_key_name_and_separator() {
    assert_eq!(
        redact("export STRIPE_KEY=sk_live_abc123XYZ9"),
        "export STRIPE_KEY=••••"
    );
    assert_eq!(redact("MY_TOKEN: 'sekrit'"), "MY_TOKEN: ••••");
    // The name must END in a suffix — bare PASSWORD isn't redacted.
    assert_eq!(redact("MY_PASSWORD=\"hunter2\""), "MY_PASSWORD=••••");
    assert_eq!(redact("PASSWORD=\"hunter2\""), "PASSWORD=\"hunter2\"");
}

#[test]
fn redact_well_known_shapes() {
    assert_eq!(redact("key sk_test_12345678 done"), "key •••• done");
    assert_eq!(redact("pk_live_abcdefgh8"), "••••");
    assert_eq!(redact("sk-ant-abcdefghijklmnop1234"), "••••");
    assert_eq!(redact("ghp_abcdefghijklmnopqrstuv"), "••••");
    assert_eq!(redact("github_pat_abcdefgh_abcdefghijklmn"), "••••");
    assert_eq!(redact("xoxb-1234567890-ab"), "••••");
    assert_eq!(redact("AKIAIOSFODNN7EXAMPLE"), "••••");
    assert_eq!(redact("AIzaSyD-1234567890_abcdefghijklmnZZ"), "••••");
    assert_eq!(
        redact("Authorization: Bearer abcdefghijklmnop"),
        "Authorization: ••••"
    );
    assert_eq!(
        redact("-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----"),
        "••••"
    );
    // Short tokens don't match their minimum lengths.
    assert_eq!(redact("sk_live_short"), "sk_live_short");
    assert_eq!(redact("ghp_short"), "ghp_short");
}

#[test]
fn words_rejects_unsafe() {
    assert_eq!(
        words("git status"),
        Some(vec!["git".into(), "status".into()])
    );
    assert_eq!(
        words("  cargo   test "),
        Some(vec!["cargo".into(), "test".into()])
    );
    assert_eq!(words("a\tb"), Some(vec!["a".into(), "b".into()]));
    assert!(words("a; b").is_none());
    assert!(words("a && b").is_none());
    assert!(words("a | b").is_none());
    assert!(words("a > out").is_none());
    assert!(words("echo $HOME").is_none());
    assert!(words("say 'hi'").is_none());
    assert!(words("say \"hi\"").is_none());
    assert!(words("").is_none());
    assert!(words("   ").is_none());
}

#[test]
fn proposed_rules() {
    // Non-shell tool covers the tool in the repo.
    let edit = proposed("/r", "Edit", "anything").unwrap();
    assert!(edit.prefix.is_empty() && edit.label() == "Edit");
    // Empty repo → nil.
    assert!(proposed("", "Bash", "ls").is_none());
    // First word becomes the prefix.
    assert_eq!(proposed("/r", "Bash", "ls -la").unwrap().prefix, vec!["ls"]);
    // Subcommand tools take two words.
    assert_eq!(
        proposed("/r", "Bash", "git push --force").unwrap().prefix,
        vec!["git", "push"]
    );
    assert_eq!(
        proposed("/r", "Bash", "git push --force").unwrap().label(),
        "git push"
    );
    // Flag-only second word can't be offered.
    assert!(proposed("/r", "Bash", "git -v").is_none());
    // Never-always first words.
    assert!(proposed("/r", "Bash", "rm -rf x").is_none());
    assert!(proposed("/r", "Bash", "sudo ls").is_none());
    assert!(proposed("/r", "Bash", "curl x").is_none());
    // Paths and env assignments can't be offered.
    assert!(proposed("/r", "Bash", "./script").is_none());
    assert!(proposed("/r", "Bash", "FOO=bar cmd").is_none());
    // Chained commands.
    assert!(proposed("/r", "Bash", "ls; pwd").is_none());
}

#[test]
fn rule_matches() {
    let git_push = proposed("/r", "Bash", "git push").unwrap();
    assert!(git_push.matches("/r", "Bash", "git push origin main"));
    assert!(git_push.matches("/r", "Bash", "git push"));
    assert!(!git_push.matches("/r", "Bash", "git status"));
    assert!(!git_push.matches("/r", "Bash", "git push; rm x")); // unsafe command
    assert!(!git_push.matches("/other", "Bash", "git push"));
    assert!(!git_push.matches("/r", "shell", "git push"));
    let edit = proposed("/r", "Edit", "x").unwrap();
    assert!(edit.matches("/r", "Edit", "any command"));
    assert!(!edit.matches("/r", "Write", "any command"));
    let ls = proposed("/r", "Bash", "ls -la").unwrap();
    assert!(ls.matches("/r", "Bash", "ls -la --color"));
    assert!(!ls.matches("/r", "Bash", "ls2"));
}

#[test]
fn rule_id_and_serde() {
    let r = AlwaysAllowRule {
        repo: "/r".into(),
        tool: "Bash".into(),
        prefix: vec!["git".into(), "status".into()],
    };
    assert_eq!(r.id(), "/r|Bash|git status");
    let json = serde_json::to_string(&r).unwrap();
    assert_eq!(serde_json::from_str::<AlwaysAllowRule>(&json).unwrap(), r);
}
