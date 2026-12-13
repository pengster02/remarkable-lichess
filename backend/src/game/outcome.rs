use crate::lichess::models::GameWinner;
use crate::protocol::GameOutcome;
use shakmaty::{Chess, Color, Position};

pub(crate) fn outcome(status: &str, winner: GameWinner) -> GameOutcome {
    // Winnerless statuses settle the live outcome. Trusting a stale color
    // invents a win, while discarding the packet loses the final position.
    let result = match (status, winner) {
        // An imported game's unknownFinish can still name a winner (lila ParseImport).
        ("aborted", _) | ("unknownFinish", GameWinner::Missing) => status,
        ("draw" | "stalemate" | "insufficientMaterialClaim", _) => "draw",
        (_, GameWinner::Color(color)) => color.fold_wb("white", "black"),
        (_, GameWinner::Invalid) => "unknown",
        ("timeout" | "outoftime", GameWinner::Missing) => "draw",
        _ => status,
    };
    // The loser is the side that resigned, flagged, left or never moved (lila
    // GameUi.gameEndStatus). The status alone cannot say which, so those labels
    // stay generic without a winner.
    let reason = match (status, winner) {
        ("resign", GameWinner::Color(winner)) => format!("{} resigned", color_name(!winner)),
        ("outoftime", GameWinner::Color(winner)) => ran_out_of_time(!winner),
        ("outoftime", _) => "Time expired".to_string(),
        ("timeout", GameWinner::Color(winner)) => left_the_game(!winner),
        ("noStart", GameWinner::Color(winner)) => format!("{} didn't move", color_name(!winner)),
        _ => termination_label(status),
    };
    GameOutcome {
        result: result.to_owned(),
        reason,
        rating_diff: None,
    }
}

fn color_name(color: Color) -> &'static str {
    color.fold_wb("White", "Black")
}

fn left_the_game(color: Color) -> String {
    format!("{} left the game", color_name(color))
}

fn ran_out_of_time(color: Color) -> String {
    format!("{} ran out of time", color_name(color))
}

/// What only the final position can tell: the cause of a `draw`, and who left
/// a drawn `timeout` or flagged in a drawn `outoftime` (the side to move, as in
/// lila GameUi.gameEndStatus). The
/// standing draw offer of an agreed draw is still set on the final frame.
pub(crate) fn final_position_reason(
    status: &str,
    winner: GameWinner,
    position: &Chess,
    fens: &[String],
    draw_offered: bool,
) -> Option<String> {
    match (status, winner) {
        ("draw", _) => draw_reason(position, fens, draw_offered).map(str::to_owned),
        ("timeout", GameWinner::Missing) => Some(left_the_game(position.turn())),
        ("outoftime", GameWinner::Missing) => Some(ran_out_of_time(position.turn())),
        _ => None,
    }
}

/// Lichess finishes automatic, claimed and agreed draws alike as `draw` and
/// names the cause from the final position, in lila Game.drawReason's order.
fn draw_reason(position: &Chess, fens: &[String], draw_offered: bool) -> Option<&'static str> {
    if position.is_insufficient_material() {
        Some("Insufficient material")
    } else if position.halfmoves() >= 100 {
        Some("Fifty moves without progress")
    } else if is_threefold(position, fens) {
        Some("Threefold repetition")
    } else if draw_offered {
        Some("Draw by agreement")
    } else {
        None
    }
}

/// Placement, side to move, castling rights and en passant: what scalachess
/// hashes for repetition. The FENs here list en passant only when a capture is
/// legal, as that hash does; comparing whole FENs would count the move clocks.
fn repetition_identity(fen: &str) -> &str {
    fen.match_indices(' ').nth(3).map_or(fen, |(end, _)| &fen[..end])
}

/// Whether the position after the last of `fens` (one per ply, the start
/// included) has occurred three times (scalachess History.threefoldRepetition).
pub(crate) fn is_threefold(position: &Chess, fens: &[String]) -> bool {
    let Some(current) = fens.last().map(|fen| repetition_identity(fen)) else { return false };
    // Positions before a capture or pawn move cannot recur.
    let window = usize::try_from(position.halfmoves()).unwrap_or(usize::MAX).saturating_add(1);
    fens.iter().rev().take(window).filter(|fen| repetition_identity(fen) == current).count() >= 3
}

/// Human-readable form of Lichess's own GameStatusName -- distinct from
/// `result` (win/loss/draw) above, since two "win"s can still differ in how
/// they actually happened (checkmate vs. an opponent resigning vs. running
/// out the clock), which win/loss/draw alone can't convey. Falls back to a
/// title-cased copy of the raw status for anything not explicitly listed here
/// (e.g. a future status Lichess adds) rather than hiding it as "unknown".
fn termination_label(status: &str) -> String {
    match status {
        "created" => "Game created".to_string(),
        "started" => "In progress".to_string(),
        "aborted" => "Aborted".to_string(),
        "mate" => "Checkmate".to_string(),
        "resign" => "Resignation".to_string(),
        "stalemate" => "Stalemate".to_string(),
        "timeout" => "Disconnection".to_string(),
        "outoftime" => "Time forfeit".to_string(),
        "draw" => "Draw".to_string(),
        "cheat" => "Cheat detected".to_string(),
        "noStart" => "First move deadline missed".to_string(),
        "unknownFinish" => "Finished".to_string(),
        "insufficientMaterialClaim" => "Draw claimed: insufficient material".to_string(),
        "variantEnd" => "Variant ending".to_string(),
        other => humanize_identifier(other),
    }
}

fn humanize_identifier(value: &str) -> String {
    let mut spaced = String::new();
    for character in value.chars() {
        if character == '_' || character == '-' {
            if !spaced.ends_with(' ') {
                spaced.push(' ');
            }
        } else {
            if character.is_uppercase() && !spaced.is_empty() && !spaced.ends_with(' ') {
                spaced.push(' ');
            }
            spaced.push(character);
        }
    }

    let mut characters = spaced.chars();
    match characters.next() {
        Some(first) => first.to_uppercase().collect::<String>() + characters.as_str(),
        None => "Unknown".to_string(),
    }
}

#[cfg(test)]
mod game_over_result_tests {
    use super::{outcome, termination_label, GameOutcome};
    use crate::lichess::models::GameWinner::{Color as Won, Invalid, Missing};
    use shakmaty::Color::{Black, White};

    #[test]
    fn a_real_winner_is_reported_for_decided_games() {
        assert_eq!(outcome("mate", Won(White)).result, "white");
        assert_eq!(outcome("resign", Won(Black)).result, "black");
        assert_eq!(outcome("outoftime", Won(White)).result, "white");
        assert_eq!(outcome("timeout", Won(Black)).result, "black");
        assert_eq!(outcome("noStart", Won(White)).result, "white");
    }

    #[test]
    fn an_explicit_abort_overrides_a_stale_winner() {
        for winner in [Missing, Won(White), Won(Black), Invalid] {
            assert_eq!(outcome("aborted", winner), GameOutcome {
                result: "aborted".into(),
                reason: "Aborted".into(),
                rating_diff: None,
            });
        }
        let resigned = outcome("resign", Invalid).with_rating_diff(Some(0));
        assert_eq!(resigned.result, "unknown");
        assert_eq!(resigned.reason, "Resignation");
        assert_eq!(resigned.rating_diff, Some(0));
    }

    #[test]
    fn draw_adjudications_preserve_the_reason_without_a_winner() {
        for (status, reason) in [
            ("draw", "Draw"),
            ("stalemate", "Stalemate"),
            ("timeout", "Disconnection"),
            ("outoftime", "Time expired"),
            ("insufficientMaterialClaim", "Draw claimed: insufficient material"),
        ] {
            let settled = outcome(status, Missing);
            assert_eq!(settled.result, "draw", "{status}");
            assert_eq!(settled.reason, reason, "{status}");
        }
    }

    #[test]
    fn winnerless_statuses_ignore_conflicting_winners_and_preserve_the_reason() {
        for winner in [Won(White), Won(Black), Invalid] {
            for (status, result, reason) in [
                ("draw", "draw", "Draw"),
                ("stalemate", "draw", "Stalemate"),
                ("insufficientMaterialClaim", "draw", "Draw claimed: insufficient material"),
            ] {
                let settled = outcome(status, winner).with_rating_diff(Some(0));
                assert_eq!(settled.result, result, "{status} {winner:?}");
                assert_eq!(settled.reason, reason);
                assert_eq!(settled.rating_diff, Some(0));
            }
        }
    }

    // lila ParseImport finishes a result without a termination as
    // unknownFinish, winner kept, and the site names that winner.
    #[test]
    fn an_unknown_finish_keeps_a_named_winner() {
        for (winner, result) in [(Won(White), "white"), (Won(Black), "black"), (Missing, "unknownFinish"), (Invalid, "unknown")] {
            let settled = outcome("unknownFinish", winner);
            assert_eq!((settled.result.as_str(), settled.reason.as_str()), (result, "Finished"), "{winner:?}");
        }
    }

    #[test]
    fn an_invalid_winner_preserves_the_ending_without_guessing_a_clock_adjudication() {
        for (status, reason) in [("outoftime", "Time expired"), ("timeout", "Disconnection")] {
            let settled = outcome(status, Invalid);
            assert_eq!(settled.result, "unknown");
            assert_eq!(settled.reason, reason);
        }
        assert_eq!(outcome("draw", Invalid).result, "draw");
    }

    #[test]
    fn game_over_reason_is_human_readable() {
        assert_eq!(
            outcome("outoftime", Won(Black)),
            GameOutcome {
                result: "black".to_string(),
                reason: "White ran out of time".to_string(),
                rating_diff: None,
            }
        );
        // As lichess.org says it (lila GameUi.gameEndStatus): who lost, and how.
        assert_eq!(outcome("resign", Won(White)).reason, "Black resigned");
        assert_eq!(outcome("resign", Won(Black)).reason, "White resigned");
        assert_eq!(outcome("outoftime", Won(White)).reason, "Black ran out of time");
        assert_eq!(outcome("resign", Missing).reason, "Resignation");
    }

    #[test]
    fn every_official_game_status_has_a_readable_label() {
        let cases = [
            ("created", "Game created"),
            ("started", "In progress"),
            ("aborted", "Aborted"),
            ("mate", "Checkmate"),
            ("resign", "Resignation"),
            ("stalemate", "Stalemate"),
            ("timeout", "Disconnection"),
            ("draw", "Draw"),
            ("outoftime", "Time forfeit"),
            ("cheat", "Cheat detected"),
            ("noStart", "First move deadline missed"),
            ("unknownFinish", "Finished"),
            ("insufficientMaterialClaim", "Draw claimed: insufficient material"),
            ("variantEnd", "Variant ending"),
        ];

        for (status, label) in cases {
            assert_eq!(termination_label(status), label);
        }

        assert_eq!(
            termination_label("futureFinishReason"),
            "Future Finish Reason"
        );
        // Other spellings read the same, with one space per break, and an
        // empty status is still named.
        assert_eq!(termination_label("future_finish--reason"), "Future finish reason");
        assert_eq!(termination_label("future_Finish"), "Future Finish");
        assert_eq!(termination_label(""), "Unknown");
    }

    #[test]
    fn the_side_that_left_or_never_moved_is_named_like_lichess() {
        for (status, winner, reason) in [
            ("timeout", Won(White), "Black left the game"),
            ("timeout", Won(Black), "White left the game"),
            ("noStart", Won(White), "Black didn't move"),
            ("noStart", Won(Black), "White didn't move"),
        ] {
            let settled = outcome(status, winner);
            assert_eq!(settled.result, if winner == Won(White) { "white" } else { "black" });
            assert_eq!(settled.reason, reason, "{status} {winner:?}");
        }
    }

    fn replayed(initial_fen: &str, moves: &str) -> (shakmaty::Chess, Vec<String>) {
        let replay = crate::game::rules::replay_uci_game(initial_fen, moves).unwrap();
        (replay.position, replay.position_history)
    }

    #[test]
    fn a_draw_is_named_from_its_final_position_in_lilas_order() {
        let reason = |fen: &str, moves: &str, offered| {
            let (position, fens) = replayed(fen, moves);
            super::final_position_reason("draw", Missing, &position, &fens, offered)
        };
        let shuffle = "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8";
        assert_eq!(reason("4k3/8/8/8/8/8/4q3/4K3 w - - 0 1", "e1e2", false).as_deref(),
            Some("Insufficient material"));
        assert_eq!(reason("8/8/8/8/8/5k2/8/R3K3 w - - 99 80", "a1a2", true).as_deref(),
            Some("Fifty moves without progress"));
        assert_eq!(reason("startpos", shuffle, true).as_deref(), Some("Threefold repetition"));
        assert_eq!(reason("startpos", &shuffle[..shuffle.len() - 5], true).as_deref(),
            Some("Draw by agreement"));
        assert_eq!(reason("startpos", "e2e4 e7e5", false), None);

        // A drawn timeout names the side that was to move; a decided one keeps its loser.
        let (position, fens) = replayed("startpos", "e2e4");
        assert_eq!(super::final_position_reason("timeout", Missing, &position, &fens, false).as_deref(),
            Some("Black left the game"));
        assert_eq!(super::final_position_reason("timeout", Won(Black), &position, &fens, false), None);
        assert_eq!(super::final_position_reason("resign", Won(Black), &position, &fens, true), None);
        // A flag against bare material is drawn, and names who flagged.
        assert_eq!(super::final_position_reason("outoftime", Missing, &position, &fens, false).as_deref(),
            Some("Black ran out of time"));
        assert_eq!(super::final_position_reason("outoftime", Won(White), &position, &fens, false), None);
    }

    #[test]
    fn threefold_compares_board_turn_castling_and_capturable_en_passant_only() {
        let threefold = |fen: &str, moves: &str| {
            let (position, fens) = replayed(fen, moves);
            super::is_threefold(&position, &fens)
        };
        assert!(!threefold("startpos", "g1f3 g8f6 f3g1 f6g8"));
        assert!(threefold("startpos", "g1f3 g8f6 f3g1 f6g8 g1f3 g8f6 f3g1 f6g8"));
        // No black pawn can take on e3, so the square after 1.e4 is not part of the position.
        assert!(threefold("startpos", "e2e4 g8f6 g1f3 f6g8 f3g1 g8f6 g1f3 f6g8 f3g1"));
        // The first king walk gives up castling, so its starting position never recurs.
        let walk = "e2e4 e7e5 e1e2 e8e7 e2e1 e7e8 e1e2 e8e7 e2e1 e7e8";
        assert!(!threefold("startpos", walk));
        assert!(threefold("startpos", &format!("{walk} e1e2 e8e7 e2e1 e7e8")));
        // Here d4 can take on e3, so the first position differs from its repeats.
        let capturable = "e2e4 e8d8 e1d1 d8e8 d1e1 e8d8 e1d1 d8e8 d1e1";
        assert!(!threefold("4k3/8/8/8/3p4/8/4P3/4K3 w - - 0 1", capturable));
        assert!(threefold("4k3/8/8/8/3p4/8/4P3/4K3 w - - 0 1", &format!("{capturable} e8d8 e1d1 d8e8 d1e1")));
    }

    #[test]
    fn a_no_winner_non_draw_status_is_reported_as_itself_not_mislabeled_a_draw() {
        // The E7 regression this guards: an aborted game has no winner but
        // was never a draw either -- BoardScreen previously showed
        // "Game over: Draw (aborted)", which is simply wrong.
        assert_eq!(outcome("aborted", Missing).result, "aborted");
        assert_eq!(outcome("noStart", Missing).result, "noStart");
        assert_eq!(outcome("cheat", Missing).result, "cheat");
        assert_eq!(outcome("unknownFinish", Missing).result, "unknownFinish");
    }
}
