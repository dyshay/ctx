use std::{fs, io::Write, path::Path};

use anyhow::Result;

pub const CONFIG_FILE: &str = "config.toml";

const DEFAULT_CONFIG_CONTENTS: &[u8] =
    b"# ctx configuration\n# ctx runs fully locally: no network access, no telemetry, no options.\n";

pub fn write_default_config(data_root: &Path) -> Result<()> {
    let path = data_root.join(CONFIG_FILE);
    if path.exists() {
        return Ok(());
    }
    let mut file = fs::File::create(&path)?;
    file.write_all(DEFAULT_CONFIG_CONTENTS)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn write_default_config_creates_file_when_absent_and_preserves_existing() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join(CONFIG_FILE);

        write_default_config(temp.path()).unwrap();
        let written = fs::read_to_string(&path).unwrap();
        assert!(
            written.contains("ctx runs fully locally"),
            "unexpected default config: {written}"
        );

        fs::write(&path, "# user customized\n").unwrap();
        write_default_config(temp.path()).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "# user customized\n");
    }
}
