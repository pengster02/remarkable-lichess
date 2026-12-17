//! Player chat in a live game: the one-tap presets the app may send and the
//! opponent lines the board shows. There is no keyboard and no history.
//!
//! Board API, pinned at lichess-org/api `294bdb4`:
//! - `POST /api/board/game/{gameId}/chat` takes a form with `room`
//!   (`player` | `spectator`) and `text`
//!   (`doc/specs/tags/board/api-board-game-gameId-chat.yaml` L8-34);
//! - the game stream's `chatLine` event carries `room`, `username` and `text`
//!   (`doc/specs/schemas/ChatLineEvent.yaml`).
//!
//! The presets are lila's (`ui/lib/src/chat/preset.ts` L30-33 at `ccfcb37`):
//! the whole `start` group, and the `end` group without "I've got to go" and
//! "Bye!".

use crate::lichess::models::{ChatLine, ChatRoom};
use crate::protocol::BackendMessage;
use std::collections::BTreeMap;
use unicode_normalization::char::canonical_combining_class;
use std::sync::{Arc, Mutex};

/// Offered from the game's start until your second move.
pub const START_PRESETS: [&str; 4] = ["Hello", "Good luck", "Have fun!", "You too!"];
/// Offered with the result once the game has ended.
pub const END_PRESETS: [&str; 3] = ["Good game", "Well played", "Thank you"];

/// lila's `Line.textMaxSize`: Lichess accepts no longer line, so a longer one
/// on the stream is cut to this length rather than shown in full.
const LINE_LIMIT: usize = 140;
// Combining marks kept on one character (see one_line): those that stack
// above or below it, and all of them, vowel signs and spacing marks too.
const MAX_STACKED_MARKS: usize = 3;
const MAX_MARKS: usize = 6;
// The canonical combining class of a virama, which a joiner follows to
// make a half form or a conjunct.
const VIRAMA: u8 = 9;

/// The only text the app writes to a Lichess chat. It can only be made from
/// the preset lists, so no other text can reach the chat request.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ChatPreset(&'static str);

impl ChatPreset {
    pub fn parse(text: &str) -> Option<Self> {
        START_PRESETS.iter().chain(END_PRESETS.iter())
            .find(|preset| **preset == text)
            .map(|preset| Self(preset))
    }

    pub fn text(self) -> &'static str {
        self.0
    }
}

/// The opponent's player-room line, ready for the board, or `None` for a
/// line the board does not show: spectator chat, your own echoed lines,
/// Lichess's system lines (draw and takeback notices the board already
/// shows), lines in an AI game, and empty lines.
pub fn opponent_line(game_id: &str, line: &ChatLine, opponent_id: Option<&str>) -> Option<BackendMessage> {
    if line.room != ChatRoom::Player {
        return None;
    }
    // A Lichess user ID is the lowercased username. The ID only exists for a
    // human opponent, and it never names the player or the "lichess" account.
    if !opponent_id.is_some_and(|id| id.eq_ignore_ascii_case(&line.username)) {
        return None;
    }
    Some(BackendMessage::ChatLine {
        game_id: game_id.to_owned(),
        username: line.username.clone(),
        text: one_line(&line.text)?,
    })
}

/// A preset this player posted, as the game stream echoes it back: proof
/// Lichess took it, even when the POST's answer was lost.
pub fn own_preset(line: &ChatLine, player_id: &str) -> Option<ChatPreset> {
    (line.room == ChatRoom::Player && line.username.eq_ignore_ascii_case(player_id))
        .then(|| ChatPreset::parse(&line.text))
        .flatten()
}

/// Untrusted text as one plain line: line breaks, tabs and other control
/// characters become spaces, and invisible direction and width marks, which
/// could reorder or hide what the name says, are dropped, as are fillers that
/// draw nothing (variation selectors and tags among them), so a line of only
/// those is empty. Combining marks stacked on one character, which would
/// paint above and below the line's slot, keep the first three: pointed
/// Hebrew's dagesh, shin dot and vowel, the most a common script stacks.
/// Vowel signs and spacing marks, which take their own place in the word
/// (Burmese "town" carries four on its first letter), are not a stack; a
/// character keeps six marks in all.
/// The joiners words and emoji need (ZWNJ, ZWJ, text and emoji presentation)
/// keep where they join something: right after a visible character that is
/// not a mark, or after a virama (Sinhala's "Sri", Devanagari's half forms),
/// and not twice running. They neither count toward a stack nor end one.
fn one_line(text: &str) -> Option<String> {
    let (mut stacked, mut marks) = (0, 0);
    let mut last: Option<char> = None;
    let visible = text.chars()
        .filter(|c| !matches!(c, '\u{200B}' | '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{FEFF}'
            | '\u{00AD}' | '\u{034F}' | '\u{061C}' | '\u{115F}' | '\u{1160}' | '\u{17B4}' | '\u{17B5}'
            | '\u{180B}'..='\u{180F}' | '\u{3164}' | '\u{FFA0}' | '\u{FE00}'..='\u{FE0D}'
            | '\u{FFF9}'..='\u{FFFB}' | '\u{1D173}'..='\u{1D17A}' | '\u{2800}'
            | '\u{E0000}'..='\u{E007F}' | '\u{E0100}'..='\u{E01EF}'))
        .filter(|&c| {
            if matches!(c, '\u{200C}' | '\u{200D}' | '\u{FE0E}' | '\u{FE0F}') {
                let joins = last.is_some_and(|previous| previous != c && !previous.is_whitespace() &&
                    !previous.is_control() && (!is_combining(previous) || canonical_combining_class(previous) == VIRAMA));
                if joins {
                    last = Some(c);
                }
                return joins;
            }
            let combining = is_combining(c);
            marks = if combining { marks + 1 } else { 0 };
            stacked = if !combining { 0 } else if canonical_combining_class(c) != 0 { stacked + 1 } else { stacked };
            let kept = stacked <= MAX_STACKED_MARKS && marks <= MAX_MARKS;
            if kept {
                last = Some(c);
            }
            kept
        })
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect::<String>();
    let line = visible.split_whitespace().collect::<Vec<_>>().join(" ");
    (!line.is_empty()).then(|| line.chars().take(LINE_LIMIT).collect())
}

// Unicode's Mark category: nonspacing, spacing and enclosing marks, in
// every script, not a list of the ones met so far. The presentation
// selectors are marks to Unicode, and joiners here.
fn is_combining(c: char) -> bool {
    !matches!(c, '\u{FE0E}' | '\u{FE0F}') && unicode_normalization::char::is_combining_mark(c)
}

/// How many lines Lichess takes from one user in `FLOOD_WINDOW`: a sixth
/// within 10 s of the fifth before it is dropped without a word (lila's
/// Flood quickPost, per user across every chat), and its POST still
/// answers ok, so the line would read as sent.
const FLOOD_LINES: usize = 5;
const FLOOD_WINDOW: std::time::Duration = std::time::Duration::from_secs(10);

/// When the account's latest lines went to Lichess (boot clock), to keep
/// the next one out of the flood window. Lichess counts only the lines it
/// took: one it refused leaves the count, while one whose answer was lost
/// stays, as it may have been taken.
#[derive(Clone, Default)]
pub struct ChatPace(Arc<Mutex<std::collections::VecDeque<std::time::Instant>>>);

impl ChatPace {
    /// How long until a line would not be dropped as a flood: the window
    /// runs from the fifth line before it.
    pub fn wait(&self, now: std::time::Instant) -> Option<std::time::Duration> {
        let sent = self.0.lock().expect("chat pace lock poisoned");
        let fifth = *sent.get(sent.len().checked_sub(FLOOD_LINES)?)?;
        FLOOD_WINDOW.checked_sub(now.saturating_duration_since(fifth)).filter(|wait| !wait.is_zero())
    }

    /// A line on its way to Lichess.
    pub fn note(&self, now: std::time::Instant) {
        let mut sent = self.0.lock().expect("chat pace lock poisoned");
        while sent.front().is_some_and(|&at| now.saturating_duration_since(at) >= FLOOD_WINDOW) {
            sent.pop_front();
        }
        sent.push_back(now);
    }

    /// A line noted at `at` that Lichess refused, so never counted.
    pub fn forget(&self, at: std::time::Instant) {
        let mut sent = self.0.lock().expect("chat pace lock poisoned");
        if let Some(index) = sent.iter().rposition(|&noted| noted == at) {
            sent.remove(index);
        }
    }
}

/// Presets already sent, or on their way, in the games that sent one most
/// recently. Kept in the backend so a reloaded frontend cannot send one twice,
/// and per game so going to another game (Next game, Back then Resume) and
/// returning cannot either.
#[derive(Clone, Default)]
pub struct SentPresets(Arc<Mutex<Vec<SentLog>>>);

/// How many games' presets are kept; the oldest goes first. Far more games
/// than anyone switches between while chatting.
const SENT_LOG_GAMES: usize = 32;

struct SentLog {
    game_id: String,
    // true once Lichess has accepted the line; false while it is on its way.
    presets: BTreeMap<ChatPreset, bool>,
}

/// What a request to send a preset should do.
#[derive(Debug, PartialEq, Eq)]
pub enum PresetClaim {
    /// Not sent in this game yet: post it.
    Post,
    /// The same preset is already on its way: its own reply will answer.
    InFlight,
    /// Already sent in this game: report it sent, post nothing.
    Sent,
}

impl SentPresets {
    pub fn claim(&self, game_id: &str, preset: ChatPreset) -> PresetClaim {
        let mut logs = self.0.lock().expect("chat preset log poisoned");
        // The game claimed last stays newest, so a game in use is never dropped.
        let log = match logs.iter().position(|log| log.game_id == game_id) {
            Some(index) => logs.remove(index),
            None => SentLog { game_id: game_id.to_owned(), presets: BTreeMap::new() },
        };
        if logs.len() >= SENT_LOG_GAMES {
            logs.remove(0);
        }
        logs.push(log);
        let log = logs.last_mut().expect("just pushed");
        match log.presets.get(&preset) {
            Some(true) => PresetClaim::Sent,
            Some(false) => PresetClaim::InFlight,
            None => {
                log.presets.insert(preset, false);
                PresetClaim::Post
            }
        }
    }

    /// Settles a claimed preset: kept as sent, or released so it can be
    /// retried unless the game stream showed it meanwhile. Whether it was sent.
    pub fn settle(&self, game_id: &str, preset: ChatPreset, sent: bool) -> bool {
        let mut logs = self.0.lock().expect("chat preset log poisoned");
        let Some(log) = logs.iter_mut().find(|log| log.game_id == game_id) else {
            return sent;
        };
        if sent {
            log.presets.insert(preset, true);
        } else if log.presets.get(&preset) == Some(&false) {
            log.presets.remove(&preset);
        }
        log.presets.get(&preset) == Some(&true)
    }

    /// A preset the game stream showed as posted. True when nothing here
    /// was waiting to report it: one lost, or sent from elsewhere.
    pub fn confirm(&self, game_id: &str, preset: ChatPreset) -> bool {
        let mut logs = self.0.lock().expect("chat preset log poisoned");
        let index = match logs.iter().position(|log| log.game_id == game_id) {
            Some(index) => index,
            None => {
                if logs.len() >= SENT_LOG_GAMES {
                    logs.remove(0);
                }
                logs.push(SentLog { game_id: game_id.to_owned(), presets: BTreeMap::new() });
                logs.len() - 1
            }
        };
        logs[index].presets.insert(preset, true).is_none()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(room: ChatRoom, username: &str, text: &str) -> ChatLine {
        ChatLine { room, username: username.into(), text: text.into() }
    }

    #[test]
    fn only_the_preset_texts_can_be_sent() {
        for text in START_PRESETS.iter().chain(END_PRESETS.iter()) {
            assert_eq!(ChatPreset::parse(text).map(ChatPreset::text), Some(*text));
        }
        for text in ["", "hello", "Good luck ", " Hello", "Good luck!", "I've got to go", "Bye!", "gg",
                     "Hello\n", "Good game; DROP TABLE"] {
            assert_eq!(ChatPreset::parse(text), None, "{text:?}");
        }
    }

    #[test]
    fn the_opponents_player_room_line_reaches_the_board() {
        assert_eq!(
            opponent_line("g1", &line(ChatRoom::Player, "MagnusFan", "Good luck!"), Some("magnusfan")),
            Some(BackendMessage::ChatLine {
                game_id: "g1".into(), username: "MagnusFan".into(), text: "Good luck!".into(),
            })
        );
    }

    #[test]
    fn spectator_own_system_and_ai_game_lines_stay_off_the_board() {
        let opponent = Some("magnusfan");
        assert_eq!(opponent_line("g1", &line(ChatRoom::Spectator, "MagnusFan", "hi all"), opponent), None);
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "beezy93", "Good luck"), opponent), None);
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "lichess", "White offers draw"), opponent), None);
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "MagnusFan", "hi"), None), None);
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "MagnusFan", " \n\t "), opponent), None);
    }

    #[test]
    fn untrusted_text_becomes_one_short_plain_line() {
        let shown = |text: &str| match opponent_line("g1", &line(ChatRoom::Player, "rival", text), Some("rival")) {
            Some(BackendMessage::ChatLine { text, .. }) => text,
            other => panic!("expected a chat line, got {other:?}"),
        };
        assert_eq!(shown("  Good\nluck,\r\n\thave   fun  "), "Good luck, have fun");
        assert_eq!(shown("ab\u{202E}cd\u{200B}ef\u{2066}gh\u{FEFF}"), "abcdefgh");
        assert_eq!(shown("bell\u{7}here"), "bell here");
        assert_eq!(shown("<b>bold</b> &amp;"), "<b>bold</b> &amp;");
        // Stacked marks keep three per character; Vietnamese and pointed
        // Hebrew keep their own, and nothing invisible starts a new stack.
        let zalgo = format!("a{}b", "\u{0301}".repeat(200));
        assert_eq!(shown(&zalgo), "a\u{0301}\u{0301}\u{0301}b");
        assert_eq!(shown(&format!("a{}", "\u{0301}\u{0301}\u{FE0F}".repeat(40))), "a\u{0301}\u{0301}\u{0301}");
        assert_eq!(shown(&format!("\u{05D0}{}", "\u{05B0}".repeat(80))), "\u{05D0}\u{05B0}\u{05B0}\u{05B0}");
        assert_eq!(shown(&format!("\u{0628}{}", "\u{064B}\u{E0041}".repeat(80))), "\u{0628}\u{064B}\u{064B}\u{064B}");
        assert_eq!(shown("\u{05E9}\u{05BC}\u{05C1}\u{05B8}"), "\u{05E9}\u{05BC}\u{05C1}\u{05B8}");
        assert_eq!(shown("Ch\u{00FA}c may m\u{1EAF}n"), "Ch\u{00FA}c may m\u{1EAF}n");
        assert_eq!(shown("e\u{0323}\u{0302} n"), "e\u{0323}\u{0302} n");
        // Marks of any script count, not only those listed once: Lao tones,
        // Devanagari's stress sign, Tibetan vowels, Arabic Extended-A,
        // musical marks. A Tibetan stack of three keeps whole.
        for (base, mark) in [('\u{0E81}', '\u{0EC8}'), ('a', '\u{0951}'), ('\u{0F40}', '\u{0F7A}'),
                             ('\u{0628}', '\u{08F0}'), ('a', '\u{1D167}')] {
            assert_eq!(shown(&format!("{base}{}", mark.to_string().repeat(50))), format!("{base}{}", mark.to_string().repeat(3)));
        }
        assert_eq!(shown("\u{0F66}\u{0F90}\u{0FB1}\u{0F7C}\u{0F44}"), "\u{0F66}\u{0F90}\u{0FB1}\u{0F7C}\u{0F44}");
        assert_eq!(shown("\u{091C}\u{093C}\u{0940}\u{0902} \u{0939}\u{093F}\u{0928}\u{094D}\u{0926}\u{0940}"),
            "\u{091C}\u{093C}\u{0940}\u{0902} \u{0939}\u{093F}\u{0928}\u{094D}\u{0926}\u{0940}");
        // Fillers that draw nothing are dropped; a line of only those is no line.
        assert_eq!(shown("g\u{00AD}g\u{3164}"), "gg");
        assert_eq!(shown("ab\u{206A}\u{206E}c\u{FFF9}d\u{1D173}e"), "abcde");
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "rival", "\u{2800}\u{2800}"), Some("rival")), None);
        // Joiners keep where they join: Persian's ZWNJ, an emoji sequence and
        // its presentation; not leading, doubled, after a mark or alone.
        assert_eq!(shown("\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}"),
            "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}");
        assert_eq!(shown("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"), "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}");
        assert_eq!(shown("\u{2764}\u{FE0F}\u{200D}\u{1F525} gg"), "\u{2764}\u{FE0F}\u{200D}\u{1F525} gg");
        assert_eq!(shown("\u{200D}a\u{200D}\u{200D}b \u{FE0F}c"), "a\u{200D}b c");
        assert_eq!(shown(&format!("a{}b", "\u{0301}\u{200D}".repeat(40))), "a\u{0301}\u{0301}\u{0301}b");
        // A joiner after a virama makes a conjunct or half form: Sinhala's
        // "Sri", Devanagari's eyelash ra and a half ka with ZWNJ.
        assert_eq!(shown("\u{0DC1}\u{0DCA}\u{200D}\u{0DBB}\u{0DD3}"), "\u{0DC1}\u{0DCA}\u{200D}\u{0DBB}\u{0DD3}");
        assert_eq!(shown("\u{0930}\u{094D}\u{200D}\u{092F}"), "\u{0930}\u{094D}\u{200D}\u{092F}");
        assert_eq!(shown("\u{0915}\u{094D}\u{200C}\u{0937}"), "\u{0915}\u{094D}\u{200C}\u{0937}");
        assert_eq!(shown("\u{0915}\u{094D}\u{200D}\u{200D}\u{0937}"), "\u{0915}\u{094D}\u{200D}\u{0937}");
        // Vowel signs and spacing marks are not a stack: Burmese "town"
        // keeps its four; a run of them keeps six.
        assert_eq!(shown("\u{1019}\u{103C}\u{102D}\u{102F}\u{1037}"), "\u{1019}\u{103C}\u{102D}\u{102F}\u{1037}");
        assert_eq!(shown(&format!("\u{0915}{}", "\u{0940}".repeat(50))), format!("\u{0915}{}", "\u{0940}".repeat(6)));
        assert_eq!(shown(&format!("a{}", "\u{0E31}\u{0301}".repeat(50))),
            "a\u{0E31}\u{0301}\u{0E31}\u{0301}\u{0E31}\u{0301}");
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "rival", "\u{200D}\u{FE0F}\u{200C}"), Some("rival")), None);
        assert_eq!(opponent_line("g1", &line(ChatRoom::Player, "rival", "\u{3164}\u{115F}\u{00AD}\u{061C}"), Some("rival")), None);
        let long = "é".repeat(500);
        assert_eq!(shown(&long).chars().count(), LINE_LIMIT);
    }

    #[test]
    fn a_sixth_line_waits_out_the_flood_window() {
        use std::time::Duration;
        let pace = ChatPace::default();
        let start = crate::boot_clock::now();
        for second in 0..5 {
            assert_eq!(pace.wait(start + Duration::from_secs(second)), None);
            pace.note(start + Duration::from_secs(second));
        }
        assert_eq!(pace.wait(start + Duration::from_secs(4)), Some(Duration::from_secs(6)));
        assert_eq!(pace.wait(start + Duration::from_secs(10)), None, "the window from the fifth line before has run");
        pace.note(start + Duration::from_secs(10));
        assert_eq!(pace.wait(start + Duration::from_secs(10)), Some(Duration::from_secs(1)));
        // A refused line leaves the count: the fifth before is older again.
        pace.forget(start + Duration::from_secs(10));
        assert_eq!(pace.wait(start + Duration::from_secs(10)), None);
        pace.note(start + Duration::from_secs(10));
        assert_eq!(pace.wait(start + Duration::from_secs(10)), Some(Duration::from_secs(1)));
    }

    #[test]
    fn each_preset_is_sent_once_per_game() {
        let sent = SentPresets::default();
        let hello = ChatPreset::parse("Hello").unwrap();
        let gg = ChatPreset::parse("Good game").unwrap();
        assert_eq!(sent.claim("g1", hello), PresetClaim::Post);
        assert_eq!(sent.claim("g1", hello), PresetClaim::InFlight);
        assert_eq!(sent.claim("g1", gg), PresetClaim::Post);
        sent.settle("g1", hello, true);
        assert_eq!(sent.claim("g1", hello), PresetClaim::Sent);
        // A failed post can be tried again.
        sent.settle("g1", gg, false);
        assert_eq!(sent.claim("g1", gg), PresetClaim::Post);
        // A new game starts a new log; a late reply from the old one changes nothing.
        assert_eq!(sent.claim("g2", hello), PresetClaim::Post);
        sent.settle("g1", gg, true);
        assert_eq!(sent.claim("g2", gg), PresetClaim::Post);
    }

    // Lichess can post a line whose answer is lost; the game stream echoes
    // this player's own lines, which settles it as sent.
    #[test]
    fn the_streams_echo_of_a_preset_marks_it_sent() {
        let gg = ChatPreset::parse("Good game").unwrap();
        assert_eq!(own_preset(&line(ChatRoom::Player, "Alice", "Good game"), "alice"), Some(gg));
        assert_eq!(own_preset(&line(ChatRoom::Player, "Bob", "Good game"), "alice"), None);
        assert_eq!(own_preset(&line(ChatRoom::Spectator, "alice", "Good game"), "alice"), None);
        assert_eq!(own_preset(&line(ChatRoom::Player, "alice", "good game!"), "alice"), None);
        let sent = SentPresets::default();
        // Echoed while in flight: the post's own answer reports it.
        assert_eq!(sent.claim("g1", gg), PresetClaim::Post);
        assert!(!sent.confirm("g1", gg));
        assert!(sent.settle("g1", gg, false), "a lost answer cannot free it");
        assert_eq!(sent.claim("g1", gg), PresetClaim::Sent);
        assert!(!sent.confirm("g1", gg), "reported once");
        // Echoed after its post failed, or sent from elsewhere: reported now.
        assert_eq!(sent.claim("g2", gg), PresetClaim::Post);
        assert!(!sent.settle("g2", gg, false));
        assert!(sent.confirm("g2", gg));
        assert!(sent.confirm("g3", gg));
        assert_eq!(sent.claim("g3", gg), PresetClaim::Sent);
    }

    // Next game, or Back then Resume, opens a fresh board: going to another
    // game and back must not let the first game's preset go again.
    #[test]
    fn a_preset_stays_sent_after_visiting_another_game() {
        let sent = SentPresets::default();
        let hello = ChatPreset::parse("Hello").unwrap();
        assert_eq!(sent.claim("a", hello), PresetClaim::Post);
        sent.settle("a", hello, true);
        assert_eq!(sent.claim("b", hello), PresetClaim::Post);
        sent.settle("b", hello, true);
        assert_eq!(sent.claim("a", hello), PresetClaim::Sent);
        assert_eq!(sent.claim("b", hello), PresetClaim::Sent);
        // A reply for a game claimed earlier still settles that game.
        let gg = ChatPreset::parse("Good game").unwrap();
        assert_eq!(sent.claim("a", gg), PresetClaim::Post);
        assert_eq!(sent.claim("b", gg), PresetClaim::Post);
        sent.settle("a", gg, true);
        assert_eq!(sent.claim("a", gg), PresetClaim::Sent);
        assert_eq!(sent.claim("b", gg), PresetClaim::InFlight);
    }

    #[test]
    fn the_log_keeps_the_most_recently_used_games() {
        let sent = SentPresets::default();
        let hello = ChatPreset::parse("Hello").unwrap();
        for game in 0..SENT_LOG_GAMES {
            let id = format!("g{game}");
            assert_eq!(sent.claim(&id, hello), PresetClaim::Post);
            sent.settle(&id, hello, true);
        }
        // g0 is used again, so g1 is now the oldest and goes first.
        assert_eq!(sent.claim("g0", hello), PresetClaim::Sent);
        assert_eq!(sent.claim("new", hello), PresetClaim::Post);
        assert_eq!(sent.claim("g0", hello), PresetClaim::Sent);
        assert_eq!(sent.claim("g2", hello), PresetClaim::Sent);
        assert_eq!(sent.claim("g1", hello), PresetClaim::Post);
    }
}
