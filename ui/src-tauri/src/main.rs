// No console window beside the application in a release build on Windows.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    reflux_app_lib::run()
}
