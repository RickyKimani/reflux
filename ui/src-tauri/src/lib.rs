// The shell is Tauri's template and its plugins, nothing of reflux's own (D2):
// the service is the sidecar `reflux serve` (D3), and everything else is the
// frontend's, through ui/src/shell.ts.
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_shell::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .run(tauri::generate_context!())
        .expect("error while running reflux");
}
