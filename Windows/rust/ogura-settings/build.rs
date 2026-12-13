// The program's manifest, linked in: common controls 6 (the system's look of the controls) and per-monitor DPI
// awareness (version 2), so that the window is sharp at any scaling and follows a move to another monitor
fn main() {
    println!("cargo:rerun-if-changed=ogura-settings.manifest");
    let target = std::env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") && target == "msvc" {
        let manifest = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("ogura-settings.manifest");
        println!("cargo:rustc-link-arg-bins=/MANIFEST:EMBED");
        println!("cargo:rustc-link-arg-bins=/MANIFESTINPUT:{}", manifest.display());
    }
}
