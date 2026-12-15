// Windows only: puts the app icon into inbox.exe (Explorer, taskbar). Does nothing elsewhere.
fn main() {
    println!("cargo:rerun-if-changed=../../packaging/windows/inbox.ico");
    #[cfg(windows)]
    {
        let mut res = winresource::WindowsResource::new();
        res.set_icon("../../packaging/windows/inbox.ico");
        res.compile().expect("Windows icon resource");
    }
}
