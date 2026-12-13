use anyhow::{Context, Result};
use std::io;
use std::path::{Path, PathBuf};

// The export contract gives the same ID to the URL and filename. A raw ID can
// escape either path. Sanitizing it could map two games to one export.
pub struct PgnGameId(String);

impl PgnGameId {
    pub fn parse(id: String) -> Option<Self> {
        Self::is_valid(&id).then_some(Self(id))
    }

    pub(crate) fn is_valid(id: &str) -> bool {
        // JSON and PGN use the same eight-character export route, including underscores.
        id.len() == 8 && id.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'_')
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

pub struct PgnExport {
    game_id: PgnGameId,
    bytes: Vec<u8>,
}

impl PgnExport {
    pub fn from_response(game_id: PgnGameId, bytes: Vec<u8>) -> Result<Self> {
        let text = std::str::from_utf8(&bytes).context("opening game PGN as UTF-8")?;
        let first = text.trim_start_matches('\u{feff}').trim_start();
        anyhow::ensure!(first.starts_with("[Event "), "Lichess returned an invalid PGN");
        // Generated exports always have one GameId. Site can refer to the imported
        // original, and trusting the request URL leaves mismatched bodies unchecked.
        let mut lines = first.lines().peekable();
        let (mut returned_id, mut result) = (None, None);
        while let Some(line) = lines.next_if(|line| line.trim_start().starts_with('[')) {
            let tag = line.trim()[1..].trim_start();
            let (name, value) = tag.split_at(tag.find(|c: char| !c.is_ascii_alphanumeric() && c != '_').unwrap_or(tag.len()));
            let (expected_name, slot) = if name.eq_ignore_ascii_case("GameId") {
                ("GameId", &mut returned_id)
            } else if name.eq_ignore_ascii_case("Result") {
                ("Result", &mut result)
            } else {
                continue;
            };
            anyhow::ensure!(slot.is_none(), "Lichess PGN repeats the {expected_name} tag");
            *slot = Some(value.strip_prefix(" \"").and_then(|value| value.strip_suffix("\"]"))
                .filter(|_| name == expected_name)
                .with_context(|| format!("Lichess PGN has an invalid {expected_name} tag"))?);
        }
        let returned_id = returned_id.context("Lichess PGN is missing the GameId tag")?;
        anyhow::ensure!(returned_id == game_id.as_str(), "Lichess returned a different game");
        let result = result.context("Lichess PGN is missing the Result tag")?;
        validate_movetext(lines, result)?;
        Ok(Self { game_id, bytes })
    }

    pub fn save(&self, config_dir: &Path) -> io::Result<PathBuf> {
        let exports = config_dir.join("exports");
        std::fs::create_dir_all(&exports)?;
        let destination = exports.join(format!("{}.pgn", self.game_id.as_str()));
        crate::storage::replace(&destination, &self.bytes)?;
        Ok(destination)
    }
}

fn validate_movetext<'a>(lines: impl Iterator<Item = &'a str>, result: &str) -> Result<()> {
    // Raw whitespace tokens confuse results with comments. Replaying SAN
    // would make saving the original depend on support for every variant.
    let mut in_comment = false;
    let mut variation_depth = 0_usize;
    let mut saw_result = false;
    for mut line in lines {
        if !in_comment && line.starts_with('%') {
            continue;
        }
        loop {
            if in_comment {
                let Some((_, rest)) = line.split_once('}') else { break };
                line = rest;
                in_comment = false;
            }
            line = line.trim_start();
            let Some(&first) = line.as_bytes().first() else { break };
            match first {
                b';' => break,
                b'{' => {
                    in_comment = true;
                    line = &line[1..];
                    continue;
                }
                b'[' | b']' | b'"' => anyhow::bail!("Lichess PGN has a tag outside the game header"),
                b'}' | b'%' => anyhow::bail!("Lichess PGN has invalid movetext"),
                _ => (),
            }
            anyhow::ensure!(!saw_result, "Lichess PGN has movetext after the final result");
            match first {
                b'(' => variation_depth += 1,
                b')' => {
                    variation_depth = variation_depth.checked_sub(1)
                        .context("Lichess PGN has an unmatched variation")?;
                }
                _ => {
                    let end = if first == b'*' {
                        1
                    } else {
                        line.find(|c: char| c.is_whitespace() || "{}();[]\"%*".contains(c))
                            .unwrap_or(line.len())
                    };
                    let (token, rest) = line.split_at(end);
                    if matches!(token, "1-0" | "0-1" | "1/2-1/2" | "*") {
                        anyhow::ensure!(variation_depth == 0 && token == result,
                            "Lichess PGN is missing a matching final result");
                        saw_result = true;
                    }
                    line = rest;
                    continue;
                }
            }
            line = &line[1..];
        }
    }
    anyhow::ensure!(saw_result && !in_comment && variation_depth == 0,
        "Lichess PGN is missing a matching final result");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_canonical_game_ids_can_name_an_export() {
        assert!(PgnGameId::parse("aB03cdEF".into()).is_some());
        assert!(PgnGameId::parse("aB_3cdEF".into()).is_some());
        for id in ["", "short", "abcdefgh1234", "xy/12abc", "../abcde", "aBcdef%0", "aB-3cdEF"] {
            assert!(PgnGameId::parse(id.into()).is_none(), "{id}");
        }
    }

    #[test]
    fn keeps_a_single_verified_pgn_byte_for_byte() {
        let game = || PgnGameId::parse("abcd1234".into()).unwrap();
        let valid = b"\xef\xbb\xbf[Event \"Imported game\"]\r\n[Site \"https://lichess.org/else1234\"]\r\n[GameId \"abcd1234\"]\r\n[Result \"1/2-1/2\"]\r\n\r\n1. e4 { [%clk 0:03:00]\r\n[Event \"annotation\"] } e5 ; [text]\r\n1/2-1/2\r\n";
        assert_eq!(PgnExport::from_response(game(), valid.to_vec()).unwrap().bytes, valid);
        let empty = b"[Event \"Aborted\"]\n[GameId \"abcd1234\"]\n[Result \"*\"]\n\n *";
        assert_eq!(PgnExport::from_response(game(), empty.to_vec()).unwrap().bytes, empty);
    }

    #[test]
    fn rejects_pgn_without_exactly_one_matching_header_identity() {
        let game = || PgnGameId::parse("abcd1234".into()).unwrap();
        for tags in [
            "",
            "[GameId \"else1234\"]\n",
            "[GameId \"Abcd1234\"]\n",
            "[gameId \"abcd1234\"]\n",
            "[GameId \"abcd1234\"]\n[GameId \"else1234\"]\n",
            "[GameId \"abcd1234\"]\n[GameId \"abcd1234\"]\n",
            "[GameId \"abcd1234\"]\n[GameId\"else1234\"]\n",
            "[GameId \"abcd1234\"]\n[Result \"0-1\"]\n",
            "[OtherTag \"[GameId \\\"abcd1234\\\"]\"]\n",
        ] {
            let pgn = format!("[Event \"Fixture\"]\n[Site \"https://lichess.org/abcd1234\"]\n{tags}[Result \"1-0\"]\n\n1. e4 e5 1-0");
            assert!(PgnExport::from_response(game(), pgn.into_bytes()).is_err(), "{tags}");
        }
    }

    #[test]
    fn rejects_truncated_or_concatenated_records() {
        let game = || PgnGameId::parse("abcd1234".into()).unwrap();
        let header = "[Event \"Fixture\"]\n[GameId \"abcd1234\"]\n[Result \"1-0\"]\n\n";
        for moves in [
            "1. e4",
            "1. e4 { running comment 1-0",
            "1. e4 ; only a comment 1-0",
            "1. e4\n% private annotation 1-0",
            "1. e4 (1. d4 1-0",
            "1. e4 (1. d4 1-0) 1-0",
            "1. e4 ) 1-0",
            "1. e4 } 1-0",
            "1. e4 % mid-line escape 1-0",
            "1. e4 0-1",
            "1. e4 1-0 1-0",
            "1. e4 1-0 e5",
            "1. e4 1-0 { comment never closed",
            "1. e4 1-0\n\n[Event \"Other\"]\n[GameId \"else1234\"]\n[Result \"1-0\"]\n\n1. d4 1-0",
        ] {
            let pgn = format!("{header}{moves}");
            assert!(PgnExport::from_response(game(), pgn.into_bytes()).is_err(), "{moves}");
        }
        assert!(PgnExport::from_response(game(), b"<html>error</html>".to_vec()).is_err());
    }

    #[test]
    fn keeps_comments_and_balanced_variations_around_the_mainline_result() {
        let game = || PgnGameId::parse("abcd1234".into()).unwrap();
        let header = "[Event \"Fixture\"]\r\n[GameId \"abcd1234\"]\r\n[Result \"1-0\"]\r\n\r\n";
        for moves in [
            "1. e4 (1. d4 (1. c4 {score: 0-1 [%clk 0:01:00]}) d5) e5 1-0{Final note.}",
            "1. e4 ; [comment]\r\n% ignore [metadata]\r\ne5 1-0; final note",
            "1. N@f3 {Variant move.} 1-0\r\n% trailing metadata",
        ] {
            let bytes = format!("{header}{moves}").into_bytes();
            assert_eq!(PgnExport::from_response(game(), bytes.clone()).unwrap().bytes, bytes);
        }
    }

    /// Backtest: Lichess-shaped exports of random finished games, with clock and
    /// evaluation comments, NAGs, side lines, wrapped lines and either line ending.
    #[test]
    fn accepts_lichess_shaped_exports_of_random_games() {
        use shakmaty::{san::SanPlus, Chess, Position};
        let mut seed = 0x2545_f491_4f6c_dd1d_u64;
        let mut next = move |n: usize| {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            (seed % n as u64) as usize
        };
        for case in 0..300 {
            let mut position = Chess::default();
            let mut sans = Vec::new();
            while sans.len() < 10 + next(150) && !position.is_game_over() {
                let moves = position.legal_moves();
                let chosen = moves[next(moves.len())];
                sans.push(SanPlus::from_move_and_play_unchecked(&mut position, chosen).to_string());
            }
            let result = ["1-0", "0-1", "1/2-1/2", "*"][next(4)];
            let mut tokens = Vec::new();
            for (ply, san) in sans.iter().enumerate() {
                if ply % 2 == 0 {
                    tokens.push(format!("{}.", ply / 2 + 1));
                } else if next(3) == 0 {
                    tokens.push(format!("{}...", ply / 2 + 1));
                }
                tokens.push(san.clone());
                match next(6) {
                    0 => tokens.push("$1".into()),
                    1 => tokens.push(format!("{{ [%eval {}.{}] [%clk 0:0{}:{:02}] }}", next(3), next(10), next(5), next(60))),
                    2 => tokens.push("{ Inaccuracy. Better was 1-0 style play (see [%eval #3]) }".into()),
                    3 if ply > 0 => tokens.push(format!("( {}. {} {{ A side line ; with text }} )", ply / 2 + 1, sans[ply - 1])),
                    _ => tokens.push(format!("{{ [%clk 0:0{}:{:02}] }}", next(5), next(60))),
                }
            }
            tokens.push(result.into());
            let newline = if next(2) == 0 { "\n" } else { "\r\n" };
            let width = [usize::MAX, 80, 40, 20][next(4)];
            let mut movetext = String::new();
            let mut line_length = 0;
            // Wrap between words, inside comments too, as PGN writers do.
            for token in tokens.join(" ").split(' ') {
                if line_length > 0 && line_length + token.len() + 1 > width {
                    movetext.push_str(newline);
                    line_length = 0;
                } else if line_length > 0 {
                    movetext.push(' ');
                    line_length += 1;
                }
                line_length += token.len();
                movetext.push_str(token);
            }
            let headers = [
                "[Event \"Rated blitz game\"]".to_owned(), "[Site \"https://lichess.org/abcd1234\"]".into(),
                "[Date \"2026.12.12\"]".into(), "[White \"O'Brien [bot]\"]".into(), "[Black \"them\"]".into(),
                format!("[Result \"{result}\"]"), "[GameId \"abcd1234\"]".into(), "[WhiteElo \"1500\"]".into(),
                "[TimeControl \"300+2\"]".into(), "[Opening \"Sicilian Defense: Najdorf Variation, English Attack\"]".into(),
                "[Termination \"Normal\"]".into(), "[Annotator \"lichess.org\"]".into(),
            ];
            let pgn = format!("{}{newline}{newline}{movetext}{newline}{newline}{newline}", headers.join(newline));
            let game = PgnGameId::parse("abcd1234".into()).unwrap();
            let export = PgnExport::from_response(game, pgn.clone().into_bytes())
                .unwrap_or_else(|error| panic!("case {case}: {error:#}\n{pgn}"));
            assert_eq!(export.bytes, pgn.as_bytes());
        }
    }

    /// Real Lichess exports, as the app asks for them (clocks, evals, opening
    /// and literate comments), all keep. REAL_PGNS names a folder of
    /// multi-game .pgn files.
    #[test]
    #[ignore = "needs REAL_PGNS"]
    fn real_lichess_exports_are_kept() {
        let folder = std::env::var("REAL_PGNS").expect("REAL_PGNS");
        let (mut kept, mut refused) = (0, Vec::new());
        for entry in std::fs::read_dir(folder).unwrap() {
            let path = entry.unwrap().path();
            if path.extension().is_none_or(|extension| extension != "pgn") {
                continue;
            }
            let text = std::fs::read_to_string(&path).unwrap();
            let mut starts: Vec<usize> = text.match_indices("\n\n[Event ").map(|(at, _)| at + 2).collect();
            starts.insert(0, 0);
            starts.push(text.len());
            for game in starts.windows(2).map(|pair| &text[pair[0]..pair[1]]) {
                let id = game.lines().find_map(|line| line.strip_prefix("[GameId \"")?.strip_suffix("\"]")).unwrap();
                let id = PgnGameId::parse(id.to_owned()).unwrap();
                match PgnExport::from_response(id, game.as_bytes().to_vec()) {
                    Ok(_) => kept += 1,
                    Err(error) => refused.push(format!("{error:#}\n{game}")),
                }
            }
        }
        println!("{kept} kept, {} refused", refused.len());
        assert!(refused.is_empty(), "{}", refused[..refused.len().min(3)].join("\n----\n"));
        assert!(kept > 0);
    }
}
