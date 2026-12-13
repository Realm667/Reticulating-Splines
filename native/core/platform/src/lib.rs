//! Platform rules: the check for a newer release, version comparison, the
//! manifests and load order of mods, and the folder for user files. It has no Godot types.

pub mod config;
pub mod console;
pub mod credentials;
pub mod dirs;
#[cfg(windows)]
pub mod instance;
pub mod mods;
pub mod paths;
pub mod pointer_source;
pub mod release;
pub mod shell;
pub mod text;
pub mod versions;
