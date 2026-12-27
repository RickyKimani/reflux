// The shell is Tauri's template, its plugins, and of reflux's own only what a
// save needs and no plugin has (D2 as amended on 2026-12-24): the service is
// the sidecar `reflux serve` (D3), and everything else is the frontend's,
// through ui/src/shell.ts.
use std::path::PathBuf;

// Off the window's thread: a disk can take its time.
#[tauri::command(async)]
fn flush(path: PathBuf) -> Result<(), String> {
    reflux_disk::flush(&path).map_err(|e| e.to_string())
}

#[tauri::command(async)]
fn liken(new: PathBuf, old: PathBuf) -> Result<(), String> {
    reflux_disk::liken(&new, &old).map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_shell::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        // Asked by shell.ts alone, never by a click on a link of the page's.
        .plugin(tauri_plugin_opener::Builder::new().open_js_links_on_click(false).build())
        .invoke_handler(tauri::generate_handler![flush, liken])
        .run(tauri::generate_context!())
        .expect("error while running reflux");
}
