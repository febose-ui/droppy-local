# Droppy Local — localization extraction spec (Phase 2)

## Architecture (decided by lead — verified empirically)

`Sources/DroppyApp/Resources/Localizable.xcstrings` is `.process`ed into
`DroppyApp_DroppyApp.bundle` as RAW JSON. Verified on macOS 26: Foundation does
NOT resolve it — `String(localized:)` and `Bundle.localizedString` return the
English fallback. SwiftUI `Text("literal")` auto-localization therefore does
NOT work in this build.

The lead owns `Sources/DroppyApp/Services/L10n.swift` (new): a resolver that
loads `Localizable.xcstrings` once (from the resources bundle, falling back to
the repo path in tests), caches it, and serves
`L10n.s("English key")` / `L10n.f("Files: %lld", n)` — resolved against
`settings.language` ("system" | "en" | "pt-PT"), fixed at launch
(language changes are restart-applied — honest label).

**Your job in your scope: every user-facing string becomes `L10n.s("English text")`.**

1. SwiftUI: `Text("Add")` → `Text(L10n.s("Add"))`; same for `Label`, `Button`,
   `Picker`, `Toggle`, `Menu`, `Section` headers, `.navigationTitle`,
   `.help`, `.badge`, `.accessibilityLabel`, `.accessibilityHint`,
   `.accessibilityValue`, `.placeholder`, `confirmationDialog` titles, tab
   labels.
   `L10n.s` returns `String` — `Text(L10n.s("x"))` renders verbatim, fine.
2. Interpolated display strings: `Text("Files: \(n)")` →
   `Text(L10n.f("Files: %lld", n))`. Specifiers: %lld Int, %@ String, %f Double.
   Manifest key = the pattern WITH specifiers ("Files: %lld").
3. AppKit/non-SwiftUI strings MUST be wrapped: `NSMenuItem(title:)`,
   `.title =`, `.toolTip =`, `alert.messageText/informativeText`,
   `NSOpenPanel.prompt/message`, `UNNotification` title/body,
   `NSStatusItem` tooltips, `NSSavePanel`, `NSAlert` buttons, attributed
   strings shown to users, `String(format:)` results shown to users.
   NOT user-facing, leave alone: `os_log`/`NSLog`, `#filePath`, errors only
   logged, internal identifiers, `SettingsKey` literals, route rawValues,
   UserDefaults keys, URLs, AppleScript sources, predicate/format strings
   never shown (e.g. `en_US_POSIX` internals), accessibility identifiers
   (NOT labels — identifiers are internal).
4. Proper nouns — record in manifest with `"proper_noun": true`, keep code as
   `L10n.s("Droppy")` too (resolver returns the key when no translation is
   needed — consistency for the coverage test): `Droppy`, `Droppy Local`,
   `Clips`, `Basket`, `Pulse`, `Laps`, app/service names (Spotify, Zoom,
   Teams, Obsidian, Alfred, Raycast, Maccy, AppleScript, Finder, Keychain,
   iCloud, Open-Meteo, LRCLIB, AirPods, AirPlay, YouTube Music, Mission
   Control, Spotlight), file formats (MP4, GIF, PDF, ZIP, RTF, JSON),
   shortcut glyphs (⌘ ⇧ ⌥ ⌃ ↩ esc), emoji-only strings, units (px, ms,
   MB, %, °C, W). Pure-emoji or pure-symbol strings may stay unwrapped —
   record as proper_noun manifest entries with a note.
5. Strings assembled by concatenation for display → rewrite as ONE
   `L10n.s("Full phrase: %@", name)` with a placeholder.
6. If the same English text appears N times — record the key ONCE.
7. Do NOT touch `Resources/Localizable.xcstrings`, Tests/, Services/L10n.swift,
   or files outside your assigned list. Do NOT run swift build/test, launch
   the app, or run mutating git commands.

## pt-PT glossary (European Portuguese — MANDATORY vocabulary)

| en | pt-PT |
| --- | --- |
| Settings | Definições |
| file tray / tray | tabuleiro de ficheiros / tabuleiro |
| notch | notch (keep) |
| island | ilha |
| launcher | launcher (keep "Pulse" as feature name) |
| shortcut (keyboard) | atalho |
| hotkey | tecla de atalho |
| toggle/switch | interruptor |
| permission | permissão |
| allow / deny / approve | permitir / recusar / aprovar |
| download | transferência |
| folder | pasta |
| file | ficheiro |
| capture / screenshot | captura / captura de ecrã |
| screen recording | gravação de ecrã |
| screen | ecrã (NEVER "tela") |
| menu bar | barra de menus |
| drop (verb, files) | largar |
| pin | fixar |
| history | histórico |
| coming later | "Mais tarde" — reuse existing wording from ComingLater.swift where present |
| battery | bateria |
| lyrics | letras |
| now playing | "A reproduzir" |
| today / tomorrow / yesterday | hoje / amanhã / ontem |
| homework | trabalhos de casa |
| schedule | horário |
| notes | notas |
| save | Guardar |
| settings | definições (NEVER "configurações") |
| new / add / delete / remove | Novo / Adicionar / Eliminar / Remover |
| search | Pesquisar |
| open / close | Abrir / Fechar |
| copy / paste | Copiar / Colar |
| share | Partilhar |
| rename | Mudar o nome |
| quit | Sair de (Apple pt-PT: "Sair de Droppy Local") |
| launch at login | Abrir ao iniciar sessão |

Style: impersonal infinitive phrasing like Apple's pt-PT UI. NO Brazilian:
"tela"→ecrã, "arquivo"→ficheiro, "configurações"→definições, "você" forms.

## Manifest format — `.agents/i18n/<scope>.json`, exactly:

```json
{
  "scope": "<scope>",
  "strings": [
    {"key": "Add", "pt-PT": "Adicionar"},
    {"key": "Files: %lld", "pt-PT": "Ficheiros: %lld"},
    {"key": "Droppy", "pt-PT": "Droppy", "proper_noun": true}
  ],
  "notes": ["odd call sites, inferred format specifiers, strings intentionally left unlocalized and why"]
}
```

- `key` = exact English source INCLUDING specifiers; verbatim punctuation/…/casing.
- `pt-PT` preserves every specifier in position order.
- Also list in "notes" any literal→L10n.s conversions of dynamic strings.

## Coverage rule your work must satisfy (lead-written test)

(a) every catalog key has a translated pt-PT value;
(b) a scanner fails on any string literal reaching a UI surface in your files
    that is not inside `L10n.s(...)` or the allow-list — i.e. literals inside
    `Text("…")`, `Label("…")`, `Button("…")`, `Picker("…")`, `Toggle("…")`,
    `Menu("…")`, `Section("…")`, `.navigationTitle("…")`, `.help("…")`,
    `.badge("…")`, `.accessibilityLabel/Hint/Value("…")`,
    `.placeholder("…")`, `NSMenuItem(title: "…")`, `.title = "…"` on UI
    objects, `.toolTip = "…"`, `.messageText/.informativeText = "…"`,
    `panel.prompt/.message = "…"`, UNUserNotification title/body literals,
    `TextField("…")`, `SecureField("…")`, `Alert` title/message literals,
    `.confirmationDialog(title: "…")`.
    Numbers-only strings ("0", "24"), single glyphs, SF Symbols names,
    format strings like "%.1f", keys/identifiers, and recorded proper nouns
    are allow-listed.
