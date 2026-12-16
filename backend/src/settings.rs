use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::path::Path;

/// Which moves wait for Confirm before they are sent: lichess's own
/// "submitMove" preference (lila `Pref.SubmitMove`), with the four choices
/// Lichess's mobile app offers for it (`Pref.SubmitMove.lichobile`).
/// Correspondence means days per move, unlimited a game with no clock at all,
/// as lila's `hasCorrespondenceClock` and `isUnlimited` tell them apart.
/// Lichess's default is correspondence only. The board applies the choice as
/// lila's `submitMovePref` does: never against the computer, and Always
/// leaves bullet out, since Lichess has no bullet bit.
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ConfirmMoves {
    Never,
    #[default]
    Correspondence,
    CorrespondenceUnlimited,
    Always,
}

impl ConfirmMoves {
    /// The saved or requested choice, or None for anything else: a typo must
    /// not turn confirmation on or off.
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "never" => Some(Self::Never),
            "correspondence" => Some(Self::Correspondence),
            "correspondence_unlimited" => Some(Self::CorrespondenceUnlimited),
            "always" => Some(Self::Always),
            _ => None,
        }
    }

    /// The single "Confirm moves" switch this choice replaced: on confirmed
    /// every move, off none.
    pub fn from_switch(enabled: bool) -> Self {
        if enabled {
            Self::Always
        } else {
            Self::Never
        }
    }

    /// A valid choice wins; otherwise the old switch, when one was sent.
    pub fn resolve(choice: Option<&str>, switch: Option<bool>) -> Option<Self> {
        choice.and_then(Self::parse).or(switch.map(Self::from_switch))
    }

    /// The choice an account's "submitMove" bits make, as Lichess's mobile
    /// app reads them (lila `Pref.SubmitMove.lichobile.serverToApp`): any
    /// clock speed means every move, correspondence with or without unlimited
    /// games its own choice, and anything else none.
    pub fn from_lichess(bits: u32) -> Self {
        const UNLIMITED: u32 = 1;
        const CORRESPONDENCE: u32 = 2;
        const CLOCK_SPEEDS: u32 = 4 | 8 | 16;
        if bits & CLOCK_SPEEDS != 0 {
            Self::Always
        } else if bits & CORRESPONDENCE != 0 {
            if bits & UNLIMITED != 0 {
                Self::CorrespondenceUnlimited
            } else {
                Self::Correspondence
            }
        } else {
            Self::Never
        }
    }
}

/// When a promotion becomes a queen without the piece picker: lichess's
/// "autoQueen" preference (lila `Pref.AutoQueen`), whose default is when
/// premoving. A premove promotes as soon as it fires, so asking then would
/// cost the premove; a move made on your turn can still underpromote.
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum AutoQueen {
    Never,
    #[default]
    Premove,
    Always,
}

impl AutoQueen {
    /// The saved or requested choice, or None for anything else.
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "never" => Some(Self::Never),
            "premove" => Some(Self::Premove),
            "always" => Some(Self::Always),
            _ => None,
        }
    }

    /// An account's "autoQueen" value (lila `Pref.AutoQueen`: 1 never,
    /// 2 when premoving, 3 always), or None for anything else.
    pub fn from_lichess(value: u8) -> Option<Self> {
        match value {
            1 => Some(Self::Never),
            2 => Some(Self::Premove),
            3 => Some(Self::Always),
            _ => None,
        }
    }

    /// The "Auto-queen promotion" switch this choice replaced: on queened
    /// every promotion, off asked for every one.
    pub fn from_switch(enabled: bool) -> Self {
        if enabled {
            Self::Always
        } else {
            Self::Never
        }
    }

    /// A valid choice wins; otherwise the old switch, when one was sent.
    pub fn resolve(choice: Option<&str>, switch: Option<bool>) -> Option<Self> {
        choice.and_then(Self::parse).or(switch.map(Self::from_switch))
    }
}

// Deserialize goes through the impl below, which migrates the old
// `move_confirmation` and `auto_queen_promotion` switches. A derived
// Deserialize would drop those keys, and a second struct listing the stored
// fields could drift from this one.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(remote = "Self")]
pub struct AppSettings {
    #[serde(default)]
    pub dark_mode: bool,
    // Replaces the `auto_queen_promotion` switch (true reads as Always, false
    // as Never, as it behaved). New users get lichess's default.
    #[serde(default)]
    pub auto_queen: AutoQueen,
    // Replaces the single `move_confirmation` switch (true reads as Always,
    // false as Never). New users get lichess's default, correspondence only:
    // a forced second tap costs real-time play, while a days-long game can
    // afford it.
    #[serde(default)]
    pub confirm_moves: ConfirmMoves,
    // E-ink-specific: when on, a selection marks only the chosen square. It
    // defaulted on while legal destinations were full-square fills (up to ~28
    // squares repainted per tap). Destinations are now small ink marks -- a dot,
    // or corner wedges on a capture -- that add about a third of a square of
    // redraw per tap on average and about one square at most in a sampled
    // game, so destinations show by default, as on Lichess. Every saved file
    // carries the key, so an explicit or previously saved choice is kept; only
    // a missing file (or one older than this setting) takes the new default.
    #[serde(default)]
    pub minimal_highlights: bool,
    // On by default, as lichess's "premove" preference is (lila Pref). Every
    // saved file carries the key, so a saved choice is kept; only a missing
    // file takes the default.
    #[serde(default = "default_true")]
    pub premoves_enabled: bool,
    #[serde(default = "default_true")]
    pub live_clock_enabled: bool,
    #[serde(default = "default_board_theme")]
    pub board_theme: String,
    #[serde(default = "default_piece_set")]
    pub piece_set: String,
    // Board display toggles -- all default on (the app's existing behavior) so an
    // upgrade doesn't silently hide anything; off is opt-in per user.
    #[serde(default = "default_true")]
    pub show_coordinates: bool,
    #[serde(default = "default_true")]
    pub show_captured_pieces: bool,
    #[serde(default = "default_true")]
    pub highlight_last_move: bool,
    // Extra guard on resign/abort, on top of the existing two-tap. Default off:
    // the two-tap already covers the common misfire, this is belt-and-suspenders.
    #[serde(default)]
    pub confirm_resign: bool,
}

fn default_true() -> bool {
    true
}

fn default_board_theme() -> String {
    "brown".to_owned()
}

fn default_piece_set() -> String {
    "cburnett".to_owned()
}

pub fn normalize_board_theme(value: &str) -> String {
    match value {
        "brown" | "blue" | "green" | "mono" => value.to_owned(),
        _ => default_board_theme(),
    }
}

pub fn normalize_piece_set(value: &str) -> String {
    match value {
        "cburnett" | "merida" | "chessnut" => value.to_owned(),
        _ => default_piece_set(),
    }
}

impl Serialize for AppSettings {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        AppSettings::serialize(self, serializer)
    }
}

impl<'de> Deserialize<'de> for AppSettings {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let mut fields = serde_json::Map::deserialize(deserializer)?;
        let choice = fields.remove("confirm_moves");
        let switch = fields.remove("move_confirmation").and_then(|value| value.as_bool());
        let queen_choice = fields.remove("auto_queen");
        let queen_switch = fields.remove("auto_queen_promotion").and_then(|value| value.as_bool());
        // A field of another shape (a hand edit, or a later version's file)
        // takes its default alone: the player's other choices are kept.
        fields.retain(|key, value| {
            let alone = serde_json::Map::from_iter([(key.clone(), value.clone())]);
            AppSettings::deserialize(serde_json::Value::Object(alone)).is_ok()
        });
        let mut settings =
            AppSettings::deserialize(serde_json::Value::Object(fields)).map_err(serde::de::Error::custom)?;
        settings.confirm_moves =
            ConfirmMoves::resolve(choice.as_ref().and_then(|value| value.as_str()), switch).unwrap_or_default();
        settings.auto_queen =
            AutoQueen::resolve(queen_choice.as_ref().and_then(|value| value.as_str()), queen_switch).unwrap_or_default();
        Ok(settings)
    }
}

impl AppSettings {
    pub fn normalized(mut self) -> Self {
        self.board_theme = normalize_board_theme(&self.board_theme);
        self.piece_set = normalize_piece_set(&self.piece_set);
        self
    }
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            dark_mode: false,
            auto_queen: AutoQueen::Premove,
            confirm_moves: ConfirmMoves::Correspondence,
            minimal_highlights: false,
            premoves_enabled: true,
            live_clock_enabled: true,
            board_theme: default_board_theme(),
            piece_set: default_piece_set(),
            show_coordinates: true,
            show_captured_pieces: true,
            highlight_last_move: true,
            confirm_resign: false,
        }
    }
}

/// Missing file, unreadable file, or corrupt JSON all degrade to defaults rather
/// than erroring out -- settings are a nice-to-have, not something that should
/// ever block the app from starting.
pub fn load(path: &Path) -> AppSettings {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .map(AppSettings::normalized)
        .unwrap_or_default()
}

// Switches this version reads only to migrate them: its own keys replace them.
const MIGRATED_KEYS: [&str; 2] = ["move_confirmation", "auto_queen_promotion"];

/// Saves the settings, keeping any keys this version does not know: a later
/// version's choices outlive a downgrade (a value it reads otherwise than this
/// one, a theme this one lacks, still goes back to this one's default).
pub fn save(path: &Path, settings: &AppSettings) -> std::io::Result<()> {
    let serde_json::Value::Object(mut fields) = serde_json::to_value(settings.clone().normalized())
        .expect("AppSettings always serializes")
    else {
        unreachable!("AppSettings serializes as an object")
    };
    let saved = std::fs::read(path).ok()
        .and_then(|bytes| serde_json::from_slice::<serde_json::Map<String, serde_json::Value>>(&bytes).ok());
    for (key, value) in saved.into_iter().flatten() {
        if !MIGRATED_KEYS.contains(&key.as_str()) {
            fields.entry(key).or_insert(value);
        }
    }
    let json = serde_json::to_vec(&fields).expect("a JSON object always serializes");
    crate::storage::replace(path, &json)
}

/// Saves the settings only while none are saved: a choice already made on the
/// tablet is never replaced. Returns whether these were saved.
pub fn seed(path: &Path, settings: &AppSettings) -> std::io::Result<bool> {
    let json = serde_json::to_vec(&settings.clone().normalized()).expect("AppSettings always serializes");
    crate::storage::create(path, &json)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_to_auto_queen_when_premoving() {
        // Lichess's own default (lila Pref.AutoQueen.PREMOVE).
        assert_eq!(AppSettings::default().auto_queen, AutoQueen::Premove);
        let settings: AppSettings = serde_json::from_str(r#"{"dark_mode":true}"#).unwrap();
        assert_eq!(settings.auto_queen, AutoQueen::Premove);
    }

    #[test]
    fn the_old_auto_queen_switch_migrates_to_always_or_never() {
        let on: AppSettings = serde_json::from_str(r#"{"auto_queen_promotion":true}"#).unwrap();
        assert_eq!(on.auto_queen, AutoQueen::Always);
        let off: AppSettings = serde_json::from_str(r#"{"auto_queen_promotion":false}"#).unwrap();
        assert_eq!(off.auto_queen, AutoQueen::Never);
        for (json, expected) in [
            (r#"{"auto_queen":"premove","auto_queen_promotion":true}"#, AutoQueen::Premove),
            (r#"{"auto_queen":"never","auto_queen_promotion":true}"#, AutoQueen::Never),
            (r#"{"auto_queen_promotion":false,"auto_queen":"always"}"#, AutoQueen::Always),
            (r#"{"auto_queen":"Always"}"#, AutoQueen::Premove),
            (r#"{"auto_queen":true,"auto_queen_promotion":false}"#, AutoQueen::Never),
            (r#"{"auto_queen":"bogus","dark_mode":true}"#, AutoQueen::Premove),
        ] {
            let settings: AppSettings = serde_json::from_str(json).unwrap();
            assert_eq!(settings.auto_queen, expected, "{json}");
        }
    }

    #[test]
    fn auto_queen_requests_resolve_a_choice_or_the_old_switch() {
        assert_eq!(AutoQueen::resolve(Some("premove"), Some(true)), Some(AutoQueen::Premove));
        assert_eq!(AutoQueen::resolve(Some("always"), None), Some(AutoQueen::Always));
        assert_eq!(AutoQueen::resolve(Some("never"), Some(true)), Some(AutoQueen::Never));
        assert_eq!(AutoQueen::resolve(None, Some(true)), Some(AutoQueen::Always));
        assert_eq!(AutoQueen::resolve(Some("later"), Some(false)), Some(AutoQueen::Never));
        assert_eq!(AutoQueen::resolve(Some("later"), None), None);
        assert_eq!(AutoQueen::resolve(None, None), None);
    }

    #[test]
    fn defaults_to_confirming_correspondence_moves_only() {
        // Lichess's own default (lila Pref.SubmitMove), replacing the old
        // off-by-default switch for new users.
        assert_eq!(AppSettings::default().confirm_moves, ConfirmMoves::Correspondence);
        let settings: AppSettings = serde_json::from_str(r#"{"auto_queen_promotion":true}"#).unwrap();
        assert_eq!(settings.confirm_moves, ConfirmMoves::Correspondence);
    }

    #[test]
    fn the_old_switch_migrates_to_always_or_never() {
        let on: AppSettings = serde_json::from_str(r#"{"move_confirmation":true}"#).unwrap();
        assert_eq!(on.confirm_moves, ConfirmMoves::Always);
        let off: AppSettings = serde_json::from_str(r#"{"move_confirmation":false}"#).unwrap();
        assert_eq!(off.confirm_moves, ConfirmMoves::Never);
        // The rest of an old file still loads around the migrated key.
        let old: AppSettings =
            serde_json::from_str(r#"{"move_confirmation":true,"premoves_enabled":true,"board_theme":"blue"}"#)
                .unwrap();
        assert_eq!(old.confirm_moves, ConfirmMoves::Always);
        assert!(old.premoves_enabled);
        assert_eq!(old.board_theme, "blue");
    }

    #[test]
    fn a_saved_choice_wins_over_the_old_switch() {
        for (json, expected) in [
            (r#"{"confirm_moves":"never","move_confirmation":true}"#, ConfirmMoves::Never),
            (r#"{"confirm_moves":"correspondence","move_confirmation":false}"#, ConfirmMoves::Correspondence),
            (r#"{"confirm_moves":"correspondence_unlimited","move_confirmation":true}"#, ConfirmMoves::CorrespondenceUnlimited),
            (r#"{"move_confirmation":false,"confirm_moves":"always"}"#, ConfirmMoves::Always),
        ] {
            let settings: AppSettings = serde_json::from_str(json).unwrap();
            assert_eq!(settings.confirm_moves, expected, "{json}");
        }
    }

    #[test]
    fn an_unknown_choice_is_not_trusted() {
        // A bad value falls back to the old switch, else to the default; it
        // never fails the whole file.
        for (json, expected) in [
            (r#"{"confirm_moves":"sometimes"}"#, ConfirmMoves::Correspondence),
            (r#"{"confirm_moves":"Always"}"#, ConfirmMoves::Correspondence),
            (r#"{"confirm_moves":true}"#, ConfirmMoves::Correspondence),
            (r#"{"confirm_moves":null,"move_confirmation":true}"#, ConfirmMoves::Always),
            (r#"{"confirm_moves":"bogus","move_confirmation":false,"dark_mode":true}"#, ConfirmMoves::Never),
        ] {
            let settings: AppSettings = serde_json::from_str(json).unwrap();
            assert_eq!(settings.confirm_moves, expected, "{json}");
        }
        let settings: AppSettings = serde_json::from_str(r#"{"confirm_moves":"bogus","dark_mode":true}"#).unwrap();
        assert!(settings.dark_mode);
    }

    #[test]
    fn requests_resolve_a_choice_or_the_old_switch() {
        assert_eq!(ConfirmMoves::resolve(Some("always"), None), Some(ConfirmMoves::Always));
        assert_eq!(ConfirmMoves::resolve(Some("correspondence"), Some(true)), Some(ConfirmMoves::Correspondence));
        assert_eq!(
            ConfirmMoves::resolve(Some("correspondence_unlimited"), Some(false)),
            Some(ConfirmMoves::CorrespondenceUnlimited)
        );
        assert_eq!(ConfirmMoves::resolve(Some("never"), Some(true)), Some(ConfirmMoves::Never));
        assert_eq!(ConfirmMoves::resolve(None, Some(true)), Some(ConfirmMoves::Always));
        assert_eq!(ConfirmMoves::resolve(Some("later"), Some(false)), Some(ConfirmMoves::Never));
        assert_eq!(ConfirmMoves::resolve(Some("later"), None), None);
        assert_eq!(ConfirmMoves::resolve(None, None), None);
    }

    #[test]
    fn saving_writes_the_choice_and_drops_the_old_switch() {
        let path = std::env::temp_dir().join(format!(
            "remarkable-lichess-settings-test-confirm-migration-{}.json",
            std::process::id()
        ));
        std::fs::write(&path, r#"{"move_confirmation":true,"auto_queen_promotion":true}"#).unwrap();
        let migrated = load(&path);
        assert_eq!(migrated.confirm_moves, ConfirmMoves::Always);
        assert_eq!(migrated.auto_queen, AutoQueen::Always);
        save(&path, &migrated).unwrap();
        let written = std::fs::read_to_string(&path).unwrap();
        assert!(written.contains(r#""confirm_moves":"always""#), "{written}");
        assert!(written.contains(r#""auto_queen":"always""#), "{written}");
        assert!(!written.contains("move_confirmation"), "{written}");
        assert!(!written.contains("auto_queen_promotion"), "{written}");
        assert_eq!(load(&path), migrated);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn defaults_to_showing_legal_destinations() {
        // Destinations are light marks now, not full-square fills.
        assert!(!AppSettings::default().minimal_highlights);
    }

    #[test]
    fn older_settings_without_the_key_show_legal_destinations() {
        let settings: AppSettings =
            serde_json::from_str(r#"{"auto_queen_promotion":true}"#).unwrap();
        assert!(!settings.minimal_highlights);
    }

    #[test]
    fn a_saved_minimal_highlights_choice_survives_the_default_change() {
        let settings: AppSettings =
            serde_json::from_str(r#"{"minimal_highlights":true}"#).unwrap();
        assert!(settings.minimal_highlights);
    }

    #[test]
    fn defaults_to_premoves_on() {
        // Lichess's own default (lila Pref premove = true).
        assert!(AppSettings::default().premoves_enabled);
        let older: AppSettings = serde_json::from_str(r#"{"dark_mode":true}"#).unwrap();
        assert!(older.premoves_enabled);
        let saved: AppSettings = serde_json::from_str(r#"{"premoves_enabled":false}"#).unwrap();
        assert!(!saved.premoves_enabled);
    }

    #[test]
    fn defaults_to_live_clock_on() {
        assert!(AppSettings::default().live_clock_enabled);
    }

    #[test]
    fn defaults_to_light_brown_cburnett_appearance() {
        let settings = AppSettings::default();
        assert!(!settings.dark_mode);
        assert_eq!(settings.board_theme, "brown");
        assert_eq!(settings.piece_set, "cburnett");
    }

    #[test]
    fn older_appearance_settings_keep_the_light_default() {
        let settings: AppSettings =
            serde_json::from_str(r#"{"board_theme":"green","piece_set":"merida"}"#).unwrap();
        assert!(!settings.dark_mode);
        assert_eq!(settings.board_theme, "green");
        assert_eq!(settings.piece_set, "merida");
    }

    #[test]
    fn older_settings_default_live_clock_on() {
        let settings: AppSettings =
            serde_json::from_str(r#"{"auto_queen_promotion":true}"#).unwrap();
        assert!(settings.live_clock_enabled);
    }

    #[test]
    fn save_then_load_round_trips_move_confirmation() {
        for (index, choice) in [
            ConfirmMoves::Never,
            ConfirmMoves::Correspondence,
            ConfirmMoves::CorrespondenceUnlimited,
            ConfirmMoves::Always,
        ]
        .into_iter()
        .enumerate()
        {
            let path = std::env::temp_dir()
                .join(format!("remarkable-lichess-settings-test-move-confirmation-{index}.json"));
            let settings = AppSettings {
                confirm_moves: choice,
                ..AppSettings::default()
            };
            save(&path, &settings).unwrap();
            assert_eq!(load(&path), settings);
            let _ = std::fs::remove_file(&path);
        }
    }

    #[test]
    fn save_then_load_round_trips_minimal_highlights() {
        let path = std::env::temp_dir().join("remarkable-lichess-settings-test-minimal-highlights.json");
        let settings = AppSettings {
            minimal_highlights: true,
            ..AppSettings::default()
        };
        save(&path, &settings).unwrap();
        assert_eq!(load(&path), settings);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn load_returns_defaults_when_file_is_missing() {
        let path = std::env::temp_dir().join("remarkable-lichess-settings-test-missing.json");
        let _ = std::fs::remove_file(&path);
        assert_eq!(load(&path), AppSettings::default());
    }

    #[test]
    fn save_then_load_round_trips() {
        let path = std::env::temp_dir().join("remarkable-lichess-settings-test-roundtrip.json");
        let settings = AppSettings {
            dark_mode: true,
            auto_queen: AutoQueen::Always,
            premoves_enabled: false,
            live_clock_enabled: false,
            board_theme: "green".to_owned(),
            piece_set: "merida".to_owned(),
            ..AppSettings::default()
        };
        save(&path, &settings).unwrap();
        assert_eq!(load(&path), settings);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn a_later_versions_keys_outlive_a_save() {
        let path = std::env::temp_dir().join(format!("remarkable-lichess-settings-later-{}.json", std::process::id()));
        std::fs::write(&path, r#"{"dark_mode":true,"future_setting":42,"future_list":[1],"move_confirmation":true,"auto_queen_promotion":false}"#).unwrap();
        let settings = AppSettings { dark_mode: false, confirm_resign: true, ..load(&path) };
        save(&path, &settings).unwrap();
        assert_eq!(load(&path), settings);
        let saved: serde_json::Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
        assert_eq!(saved["future_setting"], 42);
        assert_eq!(saved["future_list"], serde_json::json!([1]));
        assert_eq!(saved["dark_mode"], false, "this version's own keys are its choice");
        assert!(saved.get("move_confirmation").is_none() && saved.get("auto_queen_promotion").is_none(), "migrated");
        // A damaged file leaves nothing to keep.
        std::fs::write(&path, "not json").unwrap();
        save(&path, &settings).unwrap();
        assert_eq!(serde_json::from_slice::<serde_json::Value>(&std::fs::read(&path).unwrap()).unwrap(),
            serde_json::to_value(&settings).unwrap());
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn an_open_settings_reader_keeps_its_complete_previous_version() {
        let path = std::env::temp_dir().join(format!(
            "remarkable-lichess-settings-atomic-test-{}.json",
            std::process::id()
        ));
        let previous = AppSettings::default();
        save(&path, &previous).unwrap();
        let existing_reader = std::fs::File::open(&path).unwrap();
        let next = AppSettings {
            premoves_enabled: false,
            ..AppSettings::default()
        };

        save(&path, &next).unwrap();

        assert_eq!(serde_json::from_reader::<_, AppSettings>(existing_reader).unwrap(), previous);
        assert_eq!(load(&path), next);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn a_field_of_another_shape_takes_its_default_alone() {
        let settings: AppSettings = serde_json::from_str(
            r#"{"dark_mode":true,"show_coordinates":"no","board_theme":{"id":"blue"},"piece_set":"merida","confirm_resign":1}"#,
        ).unwrap();
        assert!(settings.dark_mode);
        assert!(settings.show_coordinates, "the default");
        assert_eq!(settings.board_theme, "brown");
        assert_eq!(settings.piece_set, "merida");
        assert!(!settings.confirm_resign);
    }

    #[test]
    fn load_returns_defaults_for_corrupt_json() {
        let path = std::env::temp_dir().join("remarkable-lichess-settings-test-corrupt.json");
        std::fs::write(&path, "not json").unwrap();
        assert_eq!(load(&path), AppSettings::default());
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn load_normalizes_unknown_appearance_ids() {
        let path = std::env::temp_dir().join("remarkable-lichess-settings-test-invalid-appearance.json");
        std::fs::write(&path, r#"{"board_theme":"../../bad","piece_set":"unknown"}"#).unwrap();
        assert_eq!(load(&path), AppSettings::default());
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn reads_an_accounts_submit_move_bits_as_lichess_mobile_does() {
        // lila Pref.SubmitMove: unlimited 1, correspondence 2, classical 4, rapid 8, blitz 16.
        for (bits, expected) in [
            (0, ConfirmMoves::Never),
            (1, ConfirmMoves::Never),
            (2, ConfirmMoves::Correspondence),
            (3, ConfirmMoves::CorrespondenceUnlimited),
            (4, ConfirmMoves::Always),
            (8, ConfirmMoves::Always),
            (16, ConfirmMoves::Always),
            (2 | 16, ConfirmMoves::Always),
            (31, ConfirmMoves::Always),
        ] {
            assert_eq!(ConfirmMoves::from_lichess(bits), expected, "submitMove {bits}");
        }
    }

    #[test]
    fn reads_an_accounts_auto_queen_value() {
        assert_eq!(AutoQueen::from_lichess(1), Some(AutoQueen::Never));
        assert_eq!(AutoQueen::from_lichess(2), Some(AutoQueen::Premove));
        assert_eq!(AutoQueen::from_lichess(3), Some(AutoQueen::Always));
        assert_eq!(AutoQueen::from_lichess(0), None);
        assert_eq!(AutoQueen::from_lichess(4), None);
    }

    #[test]
    fn a_seed_is_saved_only_while_no_settings_are() {
        let path = std::env::temp_dir().join(format!("remarkable-lichess-settings-test-seed-{}.json", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let seeded = AppSettings { show_coordinates: false, piece_set: "unknown".into(), ..AppSettings::default() };
        assert!(seed(&path, &seeded).unwrap());
        assert_eq!(load(&path), AppSettings { show_coordinates: false, ..AppSettings::default() }, "normalized");

        let chosen = AppSettings { dark_mode: true, ..AppSettings::default() };
        save(&path, &chosen).unwrap();
        assert!(!seed(&path, &seeded).unwrap(), "a choice made on the tablet is kept");
        assert_eq!(load(&path), chosen);
        std::fs::remove_file(path).unwrap();
    }
}
