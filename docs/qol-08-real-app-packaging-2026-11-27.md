# Real app packaging — 2026-11-27

Droppy Local is now packaged as a regular Dock-visible app:

- `Info.plist` has `LSUIElement=false`, `CFBundleIconFile=Droppy.icns`, version `1.1.0 (2)`;
- the Dock icon is on by default and the existing Settings toggles still control **Dock icon** and **Menu bar icon** independently;
- `scripts/bundle.sh` builds a full iconset at 16/32/64/128/256/512/1024 pixel backing sizes and converts it to `Droppy.icns` with `iconutil`;
- if ignored `local-assets/droppy-official-1024.png` exists, it is used as the personal-build source. Otherwise the repo-owned `Resources/DropletIcons/droppy-512.png` is the fallback. `local-assets/` is gitignored so downloaded official artwork is never committed;
- the existing install script's identity check remains in place. Installation/backup/launch evidence is collected in the final report rather than in this source commit.

The official 1024px source was downloaded from `https://getdroppy.app/assets/brand/droppy-icon-default-1024.png` for the owner's personal local build only; it is not part of the repository.
