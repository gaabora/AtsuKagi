//! The texts of the icon of the workspaces in the tray. Its drawing is `assets/workspace-tray-arrow.svg`.
//! It follows the texts of `plugins/Workspaces/WorkspaceTray.ahk`.

/// The text under the pointer.
pub fn tip(active: u8, name: &str) -> String {
    if name.is_empty() {
        format!("Workspace {active}")
    } else {
        format!("Workspace {active}: {name}")
    }
}

/// The line of a workspace in the menu. `&` is a sign of the menu, so a name has it two times.
pub fn menu_label(workspace: u8, name: &str) -> String {
    if name.is_empty() {
        format!("{workspace}. Workspace {workspace}")
    } else {
        format!("{workspace}. {}", name.replace('&', "&&"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_texts_follow_the_workspace() {
        assert_eq!((tip(3, ""), tip(3, "Mail")), ("Workspace 3".to_string(), "Workspace 3: Mail".to_string()));
        assert_eq!((menu_label(2, ""), menu_label(2, "R&D")), ("2. Workspace 2".to_string(), "2. R&&D".to_string()));
    }
}
