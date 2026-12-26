fn main() {
    println!("cargo:rerun-if-changed=gpui_ffi.manifest");
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let target_env = std::env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    if target_os == "windows" && target_env == "msvc" {
        let manifest_dir = std::env::var("CARGO_MANIFEST_DIR").unwrap();
        let manifest_path = std::path::Path::new(&manifest_dir).join("gpui_ffi.manifest");
        println!("cargo:rustc-link-arg-cdylib=/MANIFEST:EMBED");
        println!(
            "cargo:rustc-link-arg-cdylib=/MANIFESTINPUT:{}",
            manifest_path.display()
        );
    }
}
