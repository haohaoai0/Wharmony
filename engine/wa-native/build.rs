fn main() {
    napi_build_ohos::setup();
    println!("cargo:rerun-if-changed=src/call_video.cpp");
    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref()==Ok("ohos") {
        let sdk=std::path::PathBuf::from(std::env::var("OHOS_NDK_HOME").expect("OHOS_NDK_HOME")).join("native");
        let target=std::env::var("TARGET").expect("TARGET");
        let mut build=cc::Build::new();
        build.cpp(true).compiler(sdk.join("llvm/bin/clang++.exe")).archiver(sdk.join("llvm/bin/llvm-ar.exe"))
            .file("src/call_video.cpp").flag("-std=c++17").flag("-fPIC")
            .flag(format!("--sysroot={}",sdk.join("sysroot").display()))
            .flag(if target.starts_with("aarch64"){"--target=aarch64-linux-ohos"}else{"--target=x86_64-linux-ohos"})
            .include(sdk.join("sysroot/usr/include"))
            .compile("wharmony_call_video");
        for library in ["native_media_venc","native_media_vdec","native_media_core","native_media_codecbase","native_window","c++"] {
            println!("cargo:rustc-link-lib={library}");
        }
    }
}
