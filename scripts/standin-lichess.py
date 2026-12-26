#!/usr/bin/env python3
"""A stand-in Lichess for the AppLoad PC emulator.

For a backend built with the test-only `test-endpoint` feature, pointed here
with REMARKABLE_LICHESS_TEST_BASE_URL=http://127.0.0.1:PORT. It never talks
to lichess.org, and any token is accepted; signing out (DELETE /api/token)
is answered 204, as lila answers a revoked token.

One made-up account, "Me", plays one rapid game, StandIn1, as White against
"Opp" (as Black with PLAYER_COLOR=black, Opp then moving first), served on
the routes the router harness's `signed_in` fixture serves
(see docs/DEVELOPER_HANDOFF.md), and exported for Review as lila's JSON game
export does (moves in SAN). Opp answers each move after REPLY_AFTER seconds
with a legal move picked by python-chess. Every request is logged to stdout;
anything else answers 404, as Lichess does.

As on Lichess:
- A draw offer shows as the player's flag on the stream, and Opp's next move
  declines it. In a position that has occurred three times, the same request
  claims the repetition and ends the game drawn, as lila's Drawer.yes does.
- A takeback proposal is answered after a pause from TAKEBACK_ANSWERS
  (comma-separated yes/no, default "no,yes", then no). An accepted one goes
  back to before the player's last move, as lila's Rewind does; against the
  computer (below) it goes back at once.
- Resigning ends the game (status resign), and so does aborting before each
  side has moved (status aborted). Opp accepts no draw, and offers one only
  as OPPONENT_OFFERS below says.
- With OPPONENT_LEAVES set to a ply count, Opp leaves once that many plies are
  played: the game stream sends opponentGone every GONE_EVERY seconds
  (default 3), with claimWinInSeconds the whole seconds left of CLAIM_IN
  (default 6), down to 0. lila's round ticks every 5 s, but a test-endpoint
  backend drops a notice not refreshed within 4 s, so the default resends
  sooner. Opp makes no more moves unless OPPONENT_BACK (seconds after
  leaving) brings Opp back: lila's setOnline then sends opponentGone with
  gone false, and Opp plays on and does not leave again. claim-victory and
  claim-draw end the game as lila's rageQuit does: status timeout, with the
  claimer winning or no winner. lila allows a claim only in a game with a
  clock, against no computer and without the noClaimWin rule (a computer
  never leaves here), and sends opponentGone only in such a game, and before
  the claim only while the gone side's clock outlasts the wait by over 3 s.
  Claims are refused with lila's BotPlayer texts: a victory on the player's
  own turn or outside such a game "This is not the time to claim victory",
  before CLAIM_IN has run out "You cannot claim victory in this game"; a
  draw under noEarlyDraw before ply 60 "This is not the time to claim draw",
  otherwise "You cannot claim draw in this game". A victory claimed by a
  player left without mating material ends the game with no winner and is
  refused all the same, as lila's ResignForce does. Unlike lila, Opp may
  leave, and be claimed against, before each side has moved.
- RULES (comma-separated lila game rules, such as noEarlyDraw) are served on
  the game's public stream, where the backend reads a friend game's rules.
  Under noEarlyDraw, draw offers and claim-draw are refused before ply 60.
- A game paired by a seek or a pool (SOURCE=lobby or pool for the game the
  run starts with, which is otherwise a friend game, as is an accepted
  challenge's) has lila's first-move deadline until each side has moved:
  each gameState carries expiration (idleMillis since the last move or the
  start, millisToMove lila's timeForFirstMove for the speed, half again for
  Chess960, or FIRST_MOVE seconds). A second after the deadline, with the
  side to move still not moved, the game is aborted with lila's "Game
  aborted by server" in the player room, or, under the noAbort rule, ends
  noStart with the other side the winner (on lila a seek's game has no
  rules, and only a tournament's ends so; the stand-in has no tournament).
  Opp misses it when REPLY_AFTER outlasts it. A computer game, a
  correspondence game and a friend game have none.
- SOURCE=swiss makes the run's first game a Swiss tournament's, as lila
  pairs it (source swiss and a swissId wherever the game is listed), with
  lila's rules for one: its first-move time is a seek game's (only an
  arena's game is Game.isTournament); at the deadline the side to move's clock
  starts instead, a second late as lila's check runs, with nothing on the
  stream (RoundAsyncActor NoStart: startClock); it cannot be aborted
  ("This game can no longer be aborted"), so resigning before each side
  has moved loses it; takeback requests and draw offers before ply 60 are
  answered 200 and ignored, as lila's setTakeback and setDraw ignore them
  (Opp offers neither then); claims are refused ("This is not the time to
  claim victory", and "This is not the time to claim draw" before ply 60)
  and Opp's departure is never told; giving time is refused ("This game
  doesn't allow giving time"); and Opp offers no rematch.
- SOURCE=arena makes the run's first game an arena tournament's, as lila
  pairs it (source arena and a tournamentId wherever the game is listed,
  tournamentId in gameFull; GET /api/tournament/StandAr1 answers with
  berserkable unless ARENA_NO_BERSERK is set), with lila's rules for one:
  an arena's first-move time (Game.isTournament: 11, 16, 21, 25 or 30 s by
  speed, half as much again for Chess960); a missed first move loses the
  game for that side (status noStart, Finisher.noStart), with no aborted
  line; abort, takeback requests and giving time as in a Swiss game; draws,
  claims and departure notices as in any game; no rematch. POST
  .../berserk answers {"ok": true} while lila's Game.berserkable holds
  (fewer than 2 plies, a clock with time to halve) and {"error": "Cannot
  berserk"} otherwise, whatever the arena's own rule, as lila's BotPlayer
  does; the clock loses Clock.Config.berserkPenalty (half the base time,
  none when it is under 40 times the increment) and its increment, and
  nothing goes on the stream, so the clocks show it with the next move.
  With OPPONENT_BERSERKS set Opp berserks before its first move.
- NEXT_PAIRING (seconds) pairs the next game of the same arena or Swiss
  that long after one ends, while GAMES leaves one to play, as lila pairs
  an arena's players again (and a Swiss its next round): its gameStart
  names the event, the player has the other side, and its first move has
  its own deadline.
- Giving Opp time (POST /api/round/ID/add-time/SECONDS) is answered as
  lila's apiAddTime answers it, which forces past both players' moretime
  preference and noGiveTime: refused once the game is over, and otherwise
  Opp's clock gets the seconds, held to 5 to 60, with lila's notice
  ("Black + 15 seconds") on the board stream in the player room but never
  kept, so no chat read finds it, and the new times after it. A
  correspondence game says "Black gets more time" and restarts the turn's
  days.
- OPPONENT_OFFERS (comma-separated PLY:draw or PLY:takeback, such as
  "2:draw,4:takeback") has Opp offer a draw or propose a takeback with the
  move that brings the game to that ply, as Opp's flag on the stream (bdraw,
  btakeback). The player accepts with draw/yes or takeback/yes (a draw ends
  the game; a takeback goes back over Opp's move, which Opp then plays again)
  and declines with draw/no or takeback/no, or by moving, as lila's
  move does. As on lila, draw/no and takeback/no also withdraw the player's
  own offer.

- The player's chat (POST .../chat, room and text) is echoed on the board
  stream as lila does. OPPONENT_SAYS (PLY:text entries split by ";", such
  as "0:Hi there;2:Good luck") has Opp say a line with the move that brings
  the game to that ply; ply 0 as the board first opens; at the ply
  OPPONENT_RESIGNS names, just before Opp resigns; at a ply whose move ends
  the game, just before that move, as the stream ends with it (see below).
  A line lila's flood
  rule drops (security.Flood: a sixth within 10 s of the fifth before it,
  or one near either of the last two, presets aside) is answered ok and
  never echoed, as lila answers and never publishes it. GET .../chat reads
  the player room as lila keeps it (its latest 150 lines, each with its
  author's user ID), and OPPONENT_SAYS_AFTER (SECONDS:text entries split by
  ";", such as "1:gg;6:Thanks") has Opp type lines that many seconds after
  the end, which only that read finds. OPPONENT_SAYS_DURING (SECONDS:text
  entries split by ";", such as "20:Good luck") has Opp type lines that
  many seconds after the board stream first opens, whoever's turn it is,
  as a player types between moves; one due once the game is over, or once
  another game has begun, is never said. lila's persistent system lines
  (from "lichess": a draw offered, declined or accepted, a takeback
  accepted) are in the player room too, on the stream and in that read.

- As lila's GameStateStream, the board stream ends with the game's final
  state, so a line said after the end (the player's chat is still taken)
  never reaches it, and a board stream opened on a finished game sends its
  gameFull and ends.

- With NO_GAME set, the account has no game until New game makes one, as
  on lila: a real-time seek (POST /api/board/seek) is held open and paired
  PAIR_AFTER seconds later (default 2), with gameStart on the event stream,
  unless the app withdraws it (DELETE /api/board/seek) or hangs up first; a
  correspondence seek (days) answers its id and is never joined. A computer
  game (POST /api/challenge/ai) starts at once against Stockfish at the
  level asked. A challenge to any username (keepAliveStream) is listed as
  sent and answered after PAIR_AFTER seconds as CHALLENGE_ANSWER says
  (accept, the default, or decline), unless the app cancels it first; one
  the app hangs up on stays listed and is answered all the same, as lila
  keeps it (a correspondence one for two weeks).
  GET /api/challenge/ID/show answers a challenge's JSON as lila does, with
  its status: "created" while it waits, then "accepted", "declined" or
  "canceled" (the app reads it before a withdrawal, since a cancel would
  abort the game of a challenge just accepted); an id never sent is 404.
  A sent challenge is listed with the terms asked, as lila lists it (its
  timeControl, "show" such as "1.5+3", and speed). Whatever else was asked,
  the game is unrated, on the CLOCK below, with the player on the side the
  request asked for (White when it left the side to Lichess, so a Rematch,
  which asks for the other side, swaps), and Opp moving first when the
  player has Black. It is StandIn1 (StandIn2 for the run's second game, and
  so on), or an accepted challenge's ID, as lila gives a challenge's game
  the challenge's ID. It plays one game at a time, and one per run unless
  GAMES says how many: a request while a game is on, or once they are all
  played, is refused, and the log shows its terms. Once a game is over, the
  next request (a Rematch, say) starts the next game, which plays as the
  settings below say from its start, an hour after the last began. The game
  over keeps its routes under its ID, as lila keeps any game over: its
  chat, read and written (a line Opp types after its end stays in its
  room), its export, its board stream (its gameFull, then the end), its
  public stream, and its row in the history, newest first.
- CLOCK (start+increment in seconds, default 600+0, such as 90+3, or days
  per move, such as 3d) is the game's clock, with its speed, wherever
  Lichess shows them. A correspondence game's clock runs from the start,
  as lila's does, and each move earns its side the full days afresh. Each side
  starts ten seconds down (at most a tenth of its time), as if a move or
  two had gone by. As on lila the clocks run once each side has moved: a
  move is charged to its side and earns the increment, and a side whose
  time runs out loses on time (outoftime).
- Once the game is over it is the account's history (GET /api/games/user/
  ME, ndjson), with its moves and last position, as lila's export lists
  it; the rated, color and until filters apply. An aborted game is not
  listed, as lila lists only finished games unless asked for ongoing ones. A game on a clock is
  exported with each side's time left after each of its moves (clocks, in
  centiseconds), as lila's clocks=true export gives them. Its export
  (GET /game/export/ID) is that JSON, or lila's PGN when the Accept header
  asks for application/x-chess-pgn, as Save PGN does: the tags lila writes
  (GameId among them, which the app checks), then the moves, each with its
  clock ([%clk]), and the result.
- OPPONENT_MOVES (comma-separated UCI, such as "e7e5,b8c6,g8f6") are Opp's
  moves in order, each played if legal then (otherwise Opp picks one), so
  a mate can be set up either way. OPPONENT_RESIGNS (a ply count) has Opp
  resign instead of moving once the game reaches that ply.
- FEN (a position with White to move, such as "7k/P7/8/8/8/8/8/K7 w - - 0
  1"; Opp's move first when the player has Black) starts the game there,
  as lila's fromPosition: gameFull's initialFen,
  the From Position variant wherever the game is listed, and the export's
  initialFen with its moves in SAN from that position. Stalemate, bare
  kings and fifty moves without a capture or pawn move end it as lila does
  (stalemate; draw, no winner).
- VARIANT=chess960 plays Chess960 instead, from FEN (a Chess960 starting
  position, such as "qnrbbnkr/pppppppp/8/8/8/8/PPPPPPPP/QNRBBNKR w KQkq - 0
  1"; by default the standard one, number 518), as lila does: the Chess960
  variant with that initialFen, and each castle, either side's, as the
  king onto its own rook (g1h1, O-O in the export), the only form lila
  takes or sends in Chess960.
- Review's lookups answer as lila's do. GET /api/cloud-eval?fen= gives a
  stand-in engine line (six plies of the moves below, scored by the
  position's material from White's side with a fifth of a pawn to the side
  to move, or mate when the line mates) with the FEN echoed;
  CLOUD_EVAL=none answers 404 ("No cloud evaluation available for that
  position") everywhere, and a number N only up to move N, as Lichess's
  cloud holds the openings. GET /explorer/masters and /explorer/lichess
  (fen, play, variant) list up to twelve moves with made-up white, draws
  and black counts that shrink as the game goes on, each castle king onto
  rook, and an opening name for a few well-known positions; EXPLORER=none
  answers every position with no games.
- ANALYSIS (any value) exports the game as analysed: lila's analysis, one
  entry a ply, each position scored by the material once the side to move
  has taken the most it can at once (a stand-in for an engine, not one),
  and a move that costs its side a tenth, a fifth or three tenths of its
  winning chances judged an Inaccuracy, Mistake or Blunder, as lila's
  Advice judges them, with the first ranked move as the best; each player
  carries its summary (judgments counted and average centipawn loss, no
  accuracy). The history lists clocks and analysis only when asked
  (clocks=true, evals=true), and the summaries with evals or accuracy.
- INCOMING has Opp challenge the player on the CLOCK, Opp taking Black:
  "stay" leaves the challenge until the player answers it, and a number of
  seconds has Opp withdraw it that long after the start (challengeCanceled).
  As on lila it is listed (GET /api/challenge) and sent as the event stream
  opens. Accepting it starts the game on its ID (under NO_GAME, or once a
  game is over with GAMES leaving another; otherwise it is refused), and
  declining logs the reason given and sends the player challengeDeclined,
  as lila tells both players of a decline.
- INCOMING_AFTER holds Opp's challenge (INCOMING) back that many seconds:
  until then it is neither listed nor sent, and then it comes on the event
  stream, as lila sends a challenge made while the stream is open. A number
  of seconds in INCOMING then counts from its coming.
- Every game's end is sent on the event stream as gameFinish, with its
  status and winner, as lila's FinishGame is.
- OPPONENT_REMATCH (SECONDS, or SECONDS:WITHDRAW) has Opp offer a rematch
  that many seconds after a game against Opp ends, as lila's RematchOffer:
  on the event stream only, as a challenge whose ID is the next game's and
  whose rematchOf names the game over, with the sides swapped; lila keeps
  offers in its rematch cache, so GET /api/challenge never lists one, and
  its show answers 404. Accepting it starts that game (with GAMES leaving
  one to play), declining it answers ok, and WITHDRAW seconds after the
  offer Opp takes it back; neither of these last two sends an event, as
  lila's Rematcher.no drops the offer before EventStream looks it up, and
  an accept after either answers 404. Any game begun otherwise takes the
  offer away too, here only: the offer's ID is the next game's.
- A seek or challenge asking for a rated game gets one, as on lila; RATED
  (1, or WIN,LOSS,DRAW such as "12,-9,-1") has the first game, Opp's
  invitations and Opp's rematch offers rated too (a computer game never is).
  A rated game that ends unaborted moves the player's rating in its perf
  by the step for the result (8, -8 or 0 unless RATED names them), as
  gameFinish's ratingDiff and the export's and history's players tell, and
  GET /api/account then has the new rating, one game more. As lila's
  PerfKey, a game's perf is its speed's, but Chess960's own at any speed; a
  perf the account lacks starts as lila's new one (1500, provisional, no
  games). A challenge keeps the player's rating in its perf when it was made,
  and a sent challenge names the variant asked for (standard, chess960 or
  fromPosition), as lila's challenge JSON does.

Faults, to see how the app takes them:
- MOVE_FAILS (comma-separated, such as "429,500,drop,lost") takes the
  player's first legal moves, one entry each. An HTTP status answers the move
  with that status and plays none of it; Lichess answers 429 when it limits
  a client, naming no wait. A status with seconds (such as "503:5") names
  that wait in Retry-After as well, as a server down for maintenance may.
  "drop" hangs up on the move unanswered and does not play it;
  "lost" hangs up on it too, then plays it a second later, as when the
  answer is lost on the way back. Either way the app cannot tell from the
  answer whether the move was played. "gateway" answers 504 in HTML, as the
  proxy in front of lila does when it stops waiting, and plays the move a
  second later all the same, as lila may.
- ACTION_FAILS does the same to the player's first game actions besides
  moves (draw, takeback, abort, resign and claims), one entry each; a "lost"
  or "gateway" one is carried out a second after the hang-up or 504, if it
  still can be.
- CHAT_FAILS does the same to the player's first chat lines; a "lost" or
  "gateway" one is still echoed on the stream a second after the hang-up
  or 504.
- CREATE_FAILS does the same to New game's first requests under NO_GAME
  (seeks, challenges and computer games). A "lost" or "gateway" seek or
  computer game starts the game a second after the hang-up or 504; such a
  challenge is still listed as sent, and answered as CHALLENGE_ANSWER says
  after PAIR_AFTER.
- ANSWER_FAILS does the same to the player's first answers (accept or
  decline) to Opp's challenge (INCOMING); a "lost" or "gateway" one is
  carried out a second after the hang-up or 504, if the challenge still
  waits, and any other leaves it waiting.
- CANCEL_FAILS does the same to the player's first withdrawals of a
  challenge they sent: a "lost" or "gateway" cancel is carried out a second
  later, if the challenge still waits, and any other leaves it waiting.
- CHALLENGE_CUT_AFTER (seconds) cuts the connection of the first challenge
  the player sends that long after Lichess sent its JSON, as a dropped
  Wi-Fi ends the wait; lila keeps the challenge, as for any it was hung up
  on, and answers it after PAIR_AFTER unless the app cancels it.
- LOOKUP_FAILS does the same to the first cloud evaluations and opening
  explorer reads; a "lost" or "gateway" one is a read, so nothing follows.
- CHAT_READ_FAILS does the same to the first chat reads (GET .../chat),
  the game's or one over's; a "lost" or "gateway" one is a read, so nothing
  follows. Lichess's 429 names no wait, so the app waits its minute.
- PLAYING_FAILS does the same to the first reads of the account's games in
  progress (GET /api/account/playing, Home's list); a "lost" or "gateway"
  one is a read, so nothing follows.
- HISTORY_FAILS does the same to the first reads of the account's finished
  games (GET /api/games/user, History's pages), and EXPORT_FAILS to the
  first game exports (GET /game/export, the game's or one over's, which
  Review and Save PGN read); a "lost" or "gateway" one is a read, so
  nothing follows.
- DROP_STREAM_AFTER (seconds) cuts the board stream's connection once, that
  long after it opened, with no end to the response: the app has to notice
  and open it again.
- SIGN_IN_AFTER (seconds) holds the answers to the sign-in check (POST
  /api/token/test and GET /api/account) that long, as a round trip to
  lichess.org takes: the app's startup screen waits for them. GET
  /api/account is also Home's ratings read.
- PLAYING_AFTER (seconds) holds the answer to GET /api/account/playing,
  Home's games list, that long: Home shows its cached list until it lands.

Needs python-chess (pip install chess).

Usage: scripts/standin-lichess.py PORT
"""
import json
import math
import os
import random
import socket
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import chess

# Lichess game IDs are eight characters; the backend refuses any other.
GAME = "StandIn1"
# lila's chess.Status IDs for the ends a game here can have.
STATUS_IDS = {"aborted": 25, "mate": 30, "resign": 31, "stalemate": 32, "timeout": 33, "draw": 34,
              "outoftime": 35, "noStart": 37}
# The streams open to the game, by kind: its board stream
# (/api/board/game/stream/ID) and its public one (/api/stream/game/ID).
BOARD_STREAM = "board stream"
PUBLIC_STREAM = "public stream"
EVENT_STREAM = "/api/stream/event"
PERF = {"games": 40, "rating": 1500, "rd": 60, "prog": 10, "prov": False}
# lila's Perf.default: Glicko 1500 with deviation 500, no games yet.
NEW_PERF = {"games": 0, "rating": 1500, "rd": 500, "prog": 0, "prov": True}
ROUTES = {
    "GET /api/account": {"id": "me", "username": "Me", "perfs": {
        "bullet": dict(PERF, rating=1410), "blitz": dict(PERF, rating=1532), "rapid": dict(PERF, rating=1605),
        "classical": dict(PERF, rating=1650), "correspondence": dict(PERF, rating=1700)}},
    "GET /api/users/status": [],
    "GET /api/account/preferences": {"prefs": {"takeback": 3, "moretime": 2, "autoQueen": 2, "premove": True,
                                               "submitMove": 0, "confirmResign": 1}, "language": "en-GB"},
}
# lila Game.rulePreventsDraw: noEarlyDraw holds until ply 60.
EARLY_DRAW_PLIES = 60
# The player room's lines lila keeps per game (ChatApi's push slices to the
# latest 150), which GET .../chat reads.
CHAT_KEPT = 150
# How long after hanging up a "lost" move, action or chat line (MOVE_FAILS,
# ACTION_FAILS, CHAT_FAILS) it is carried out: within the 5 s the board waits
# for a move on the stream.
LOST_AFTER = 1.0

# scalachess Clock.Config.limitString for the starts below a minute and 90 s.
LIMIT_GLYPHS = {15: "¼", 30: "½", 45: "¾", 90: "1.5"}


def asked_color(form):
    """The side a seek, challenge or computer game asked for: white, black
    or random."""
    color = form.get("color", ["random"])[0]
    return color if color in ("white", "black") else "random"


def time_control(form):
    """A challenge's timeControl and speed as lila writes them for the terms
    in a challenge request's form."""
    if "clock.limit" in form:
        limit = int(form["clock.limit"][0])
        increment = int(form.get("clock.increment", ["0"])[0])
        shown = str(limit // 60) if limit % 60 == 0 else LIMIT_GLYPHS.get(limit, f"{round(limit / 60, 2):g}")
        # lila's Speed: the estimate is the start plus 40 increments.
        estimate = limit + 40 * increment
        speed = ("ultraBullet" if estimate < 30 else "bullet" if estimate < 180 else "blitz" if estimate < 480
                 else "rapid" if estimate < 1500 else "classical")
        return {"type": "clock", "limit": limit, "increment": increment, "show": f"{shown}+{increment}"}, speed
    if "days" in form:
        return {"type": "correspondence", "daysPerTurn": int(form["days"][0])}, "correspondence"
    return {"type": "unlimited"}, "correspondence"


# lila's Source.expirable, of the sources the stand-in pairs games from, and
# its timeForFirstMove outside tournaments, in seconds by speed (else 35).
EXPIRABLE_SOURCES = ("lobby", "pool", "swiss", "arena")
# The sources of a mandatory game (lila's Game.isMandatory, simuls aside).
MANDATORY_SOURCES = ("swiss", "arena")
# lila's timeForFirstMove for an arena's game (Game.isTournament), else 30.
ARENA_FIRST_MOVE_SECONDS = {"ultraBullet": 11, "bullet": 16, "blitz": 21, "rapid": 25}
# lila's Game.swissPreventsDraw: no draw before this ply in a Swiss game.
SWISS_DRAW_PLIES = 60
FIRST_MOVE_SECONDS = {"ultraBullet": 15, "bullet": 20, "blitz": 25, "rapid": 30}

PERF_NAMES = {"ultraBullet": "UltraBullet", "bullet": "Bullet", "blitz": "Blitz", "rapid": "Rapid",
              "classical": "Classical", "correspondence": "Correspondence", "chess960": "Chess960"}
# The variants a challenge may ask for, as lila's challenge JSON names them.
VARIANT_NAMES = {"standard": "Standard", "chess960": "Chess960", "fromPosition": "From Position"}
# lila's texts for the decline reasons the stand-in names; any other key is
# sent without one.
DECLINE_REASONS = {"generic": "I'm not accepting challenges at the moment.",
                   "later": "This is not the right time for me, please ask again later."}
REFUSED = "This action is not allowed"
# The Swiss tournament a SOURCE=swiss game belongs to.
SWISS_ID = "StandSw1"
# The arena a SOURCE=arena game belongs to.
ARENA_ID = "StandAr1"
# The game actions besides moves, which ACTION_FAILS takes.
ACTIONS = ("draw/yes", "draw/true", "draw/no", "draw/false", "takeback/yes", "takeback/true",
           "takeback/no", "takeback/false", "abort", "resign", "claim-victory", "claim-draw")


def env_float(name, default):
    return float(os.environ.get(name) or default)


class Status(int):
    """An HTTP status a fault answers with, and the wait its Retry-After
    names (seconds), if any."""
    def __new__(cls, code, retry_after=None):
        status = super().__new__(cls, code)
        status.retry_after = retry_after
        return status


def failures(environ, name):
    """Reads a MOVE_FAILS-style list: HTTP statuses (each with the seconds its
    Retry-After names, as 503:5, or none), drop, lost or gateway."""
    found = []
    for failure in (environ.get(name) or "").split(","):
        failure = failure.strip()
        if not failure:
            continue
        if failure in ("drop", "lost", "gateway"):
            found.append(failure)
            continue
        code, _, wait = failure.partition(":")
        if not code.isdigit() or (wait and not wait.isdigit()):
            raise ValueError(f"{name}: {failure} is neither a status (with seconds to wait, or none) "
                             "nor drop, lost or gateway")
        found.append(Status(int(code), int(wait) if wait else None))
    return found


class Flood:
    """lila's security.Flood for the account's chat lines, in every game and
    room: a line is dropped when the fifth line before it, of those taken,
    came under 10 s earlier, or when it is near either of the two lines
    taken last (Levenshtein distance under an eighth of the shorter, at
    least 2), unless it is one of the preset texts lila's passList names.
    Lines taken are forgotten a minute after the last line, as lila's cache
    expires a minute after access."""

    NUMBER = 4
    SECONDS = 10
    PASS = {"Hello", "Good luck", "Have fun!", "You too!", "Good game", "Well played",
            "Thank you", "I've got to go", "Bye!"}

    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.taken = []  # (text, when), newest first
        self.accessed = None

    @staticmethod
    def distance(a, b):
        row = list(range(len(b) + 1))
        for i, ca in enumerate(a, 1):
            previous, row[0] = row[0], i
            for j, cb in enumerate(b, 1):
                previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (ca != cb))
        return row[len(b)]

    def similar(self, a, b):
        return self.distance(a, b) < max(2, min(len(a), len(b)) >> 3)

    def allow(self, text):
        now = self.clock()
        if self.accessed is not None and now - self.accessed >= 60:
            self.taken = []
        self.accessed = now
        duplicate = text not in self.PASS and any(self.similar(old, text) for old, _ in self.taken[:2])
        quick = len(self.taken) > self.NUMBER and now - self.taken[self.NUMBER][1] < self.SECONDS
        if duplicate or quick:
            return False
        self.taken.insert(0, (text, now))
        return True


PIECE_VALUES = {chess.PAWN: 1, chess.KNIGHT: 3, chess.BISHOP: 3, chess.ROOK: 5, chess.QUEEN: 9}
# Positions the explorer names, by EPD, as lila's explorer names them.
OPENINGS = {
    "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq -": ("B00", "King's Pawn Game"),
    "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -": ("C20", "King's Pawn Game"),
    "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq -": ("C40", "King's Knight Opening"),
    "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -": ("B20", "Sicilian Defense"),
    "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq -": ("A40", "Queen's Pawn Game"),
}
EXPLORER_GAMES = {"masters": 2_000_000, "lichess": 500_000_000}


def material(board):
    """White's material lead in pawns."""
    return sum(value * (len(board.pieces(piece, chess.WHITE)) - len(board.pieces(piece, chess.BLACK)))
               for piece, value in PIECE_VALUES.items())


def ranked_moves(board):
    """The legal moves in a fixed order standing in for an engine's and the
    games' preference: mates, then the biggest captures, checks, and moves
    toward the centre (e4 and d4 lead from the start)."""
    def key(move):
        captured = board.piece_at(move.to_square)
        gain = PIECE_VALUES.get(captured.piece_type, 0) if captured else (1 if board.is_en_passant(move) else 0)
        board.push(move)
        mate, check = board.is_checkmate(), board.is_check()
        board.pop()
        file, rank = chess.square_file(move.to_square), chess.square_rank(move.to_square)
        centre = abs(file - 3.5) + abs(rank - 3.5)
        return (not mate, -gain, not check, centre, move.uci())
    return sorted(board.legal_moves, key=key)


PGN_TERMINATION = {"outoftime": "Time forfeit", "timeout": "Abandoned", "noStart": "Abandoned"}


def export_pgn(game):
    """A game's export as lila's PGN gives it (Accept: application/x-chess-pgn):
    its tags, then its moves with each one's clock, as clocks=true adds them."""
    sides = {side: game["players"].get(side, {}) for side in ("white", "black")}
    name = {side: player.get("user", {}).get("name") or (f"lichess AI level {player['aiLevel']}"
            if "aiLevel" in player else "Anonymous") for side, player in sides.items()}
    result = ("*" if game["status"] in ("created", "started")
              else {"white": "1-0", "black": "0-1"}.get(game.get("winner"), "1/2-1/2"))
    started = time.gmtime(game["createdAt"] / 1000)
    date = time.strftime("%Y.%m.%d", started)
    clock = game.get("clock")
    tags = [("Event", f"{'Rated' if game['rated'] else 'Casual'} {game['speed']} game"),
            ("Site", f"https://lichess.org/{game['id']}"), ("Date", date),
            ("White", name["white"]), ("Black", name["black"]), ("Result", result), ("GameId", game["id"]),
            ("UTCDate", date), ("UTCTime", time.strftime("%H:%M:%S", started))]
    tags += [(f"{side.capitalize()}Elo", str(sides[side]["rating"])) for side in ("white", "black")
             if "rating" in sides[side]]
    tags.append(("Variant", {"chess960": "Chess960", "fromPosition": "From Position"}.get(game["variant"], "Standard")))
    tags.append(("TimeControl", f"{clock['initial']}+{clock['increment']}" if clock else "-"))
    if "initialFen" in game:
        tags += [("FEN", game["initialFen"]), ("SetUp", "1")]
    tags.append(("Termination", "Unterminated" if result == "*"
                 else PGN_TERMINATION.get(game["status"], "Normal")))
    board = chess.Board(game.get("initialFen") or chess.STARTING_FEN, chess960=game["variant"] == "chess960")
    clocks, words = game.get("clocks", []), []
    for ply, san in enumerate(game["moves"].split()):
        if board.turn == chess.WHITE:
            words.append(f"{board.fullmove_number}.")
        elif ply == 0:
            words.append(f"{board.fullmove_number}...")
        words.append(san)
        board.push_san(san)
        if ply < len(clocks):
            seconds = clocks[ply] // 100
            words.append(f"{{ [%clk {seconds // 3600}:{seconds // 60 % 60:02}:{seconds % 60:02}] }}")
    words.append(result)
    return "".join(f'[{tag} "{value}"]\n' for tag, value in tags) + "\n" + " ".join(words) + "\n\n\n"


def position_score(board):
    """Centipawns from White's side for ANALYSIS: the material once the side
    to move has made its biggest capture, if it has one."""
    score = 100 * material(board)
    if not board.is_game_over():
        move = ranked_moves(board)[0]
        if board.is_capture(move):
            board.push(move)
            score = 100 * material(board)
            board.pop()
    return score


def winning_chances(cp):
    """lila's winning chances (-1 to 1) for centipawns from one side."""
    return 2 / (1 + math.exp(-0.00368208 * cp)) - 1


def cloud_eval(fen, up_to=None):
    """lila's /api/cloud-eval (multiPv 1) for a FEN: (status, body). A line
    of the ranked moves, scored by the position's material (centipawns from
    White's side, 20 to the side to move) or as mate when the line mates.
    up_to is the last move number the cloud holds (None for all, 0 for
    none)."""
    fen = fen.replace("_", " ").strip()
    missing = (404, {"error": "No cloud evaluation available for that position"})
    try:
        board = chess.Board(fen)
    except ValueError:
        return missing
    if not board.is_valid() or board.is_game_over() or (up_to is not None and board.fullmove_number > up_to):
        return missing
    score = 100 * material(board) + (20 if board.turn == chess.WHITE else -20)
    line = []
    for _ in range(6):
        if board.is_game_over():
            break
        move = ranked_moves(board)[0]
        line.append(move.uci())
        board.push(move)
    pv = {"moves": " ".join(line)}
    if board.is_checkmate():
        moves = (len(line) + 1) // 2
        pv["mate"] = moves if board.turn == chess.BLACK else -moves
    else:
        pv["cp"] = score
    return 200, {"fen": fen, "knodes": 4096, "depth": 36, "pvs": [pv]}


def explorer(database, query, empty=False):
    """lila's opening explorer (/masters or /lichess) for fen plus play:
    (status, body). Up to twelve of the ranked moves, the first in half the
    games and each next in half as many, fewer games the later the
    position; a castle is written king onto rook."""
    fen = query.get("fen", [chess.STARTING_FEN])[0]
    chess960 = query.get("variant", ["standard"])[0] == "chess960"
    try:
        board = chess.Board(fen, chess960=chess960)
        for uci in filter(None, query.get("play", [""])[0].split(",")):
            board.push(board.parse_uci(uci))
    except ValueError as error:
        return 400, {"error": f"Invalid position: {error}"}
    total = 0 if empty else EXPLORER_GAMES[database] // 4 ** ((board.fullmove_number - 1) * 2 + (board.turn == chess.BLACK))
    draw_share = 0.45 if database == "masters" else 0.08
    moves = []
    for index, move in enumerate(ranked_moves(board)[:12]):
        games = total >> (index + 1)
        if games == 0:
            break
        white = int(games * (0.30 + 0.04 * (index % 4)))
        draws = int(games * draw_share)
        moves.append({"uci": board.uci(move, chess960=True), "san": board.san(move), "averageRating": 2400 - 10 * index,
                      "white": white, "draws": draws, "black": games - white - draws, "game": None, "opening": None})
    eco = OPENINGS.get(board.epd())
    return 200, {"white": sum(move["white"] for move in moves), "draws": sum(move["draws"] for move in moves),
                 "black": sum(move["black"] for move in moves), "moves": moves, "topGames": [],
                 "opening": {"eco": eco[0], "name": eco[1]} if eco else None}


class Game:
    """The one game's state, its open streams and the opponent's behaviour."""

    def __init__(self, environ=os.environ):
        self.lock = threading.Lock()
        # A game from a position (lila's fromPosition) when FEN is given,
        # or Chess960 from FEN's starting position, with White to move: the
        # player's move, or Opp's when the player has Black.
        self.chess960 = environ.get("VARIANT") == "chess960"
        if environ.get("VARIANT") not in (None, "", "chess960"):
            raise ValueError(f"VARIANT: {environ.get('VARIANT')} is not chess960")
        self.initial_fen = environ.get("FEN") or (chess.STARTING_FEN if self.chess960 else None)
        board = self.start_board()
        if self.initial_fen and (board.turn != chess.WHITE or not board.is_valid()):
            raise ValueError(f"FEN: {self.initial_fen} is no legal position with White to move")
        if self.chess960 and board.chess960_pos() is None:
            raise ValueError(f"FEN: {self.initial_fen} is no Chess960 starting position")
        self.environ = environ
        self.reply_after = float(environ.get("REPLY_AFTER") or 1.5)
        self.answer_after = float(environ.get("ANSWER_AFTER") or 2.5)
        leaves = environ.get("OPPONENT_LEAVES")
        self.leaves_after = int(leaves) if leaves else None
        self.claim_in = int(environ.get("CLAIM_IN") or 6)
        self.gone_every = float(environ.get("GONE_EVERY") or 3)
        back = environ.get("OPPONENT_BACK")
        self.back_after = float(back) if back else None
        self.rules = [rule for rule in (environ.get("RULES") or "").split(",") if rule]
        self.move_failures = failures(environ, "MOVE_FAILS")
        self.action_failures = failures(environ, "ACTION_FAILS")
        self.chat_failures = failures(environ, "CHAT_FAILS")
        self.flood = Flood()
        self.create_failures = failures(environ, "CREATE_FAILS")
        self.answer_failures = failures(environ, "ANSWER_FAILS")
        self.cancel_failures = failures(environ, "CANCEL_FAILS")
        self.lookup_failures = failures(environ, "LOOKUP_FAILS")
        self.chat_read_failures = failures(environ, "CHAT_READ_FAILS")
        self.playing_failures = failures(environ, "PLAYING_FAILS")
        self.history_failures = failures(environ, "HISTORY_FAILS")
        self.export_failures = failures(environ, "EXPORT_FAILS")
        cloud = environ.get("CLOUD_EVAL") or "all"
        self.cloud_up_to = None if cloud == "all" else 0 if cloud == "none" else int(cloud)
        self.explorer_empty = environ.get("EXPLORER") == "none"
        self.analysed = bool(environ.get("ANALYSIS"))
        drop = environ.get("DROP_STREAM_AFTER")
        self.drop_after = float(drop) if drop else None
        self.streams = {EVENT_STREAM: [], BOARD_STREAM: [], PUBLIC_STREAM: []}
        # Each open board stream's writer -> what ends it.
        self.board_ends = {}
        self.random = random.Random(7)
        self.started = not environ.get("NO_GAME")
        # The games still to play after this one (GAMES), and those over,
        # by ID, as lila keeps them; each game begins an hour after the last.
        self.games_left = int(environ.get("GAMES") or 1) - 1
        if self.games_left < 0:
            raise ValueError(f"GAMES: {environ.get('GAMES')} is no number of games")
        self.past = {}
        self.created_at = 1_700_000_000_000
        # An accepted challenge's game takes the challenge's ID, as on lila.
        self.id = GAME
        self.source = environ.get("SOURCE") or "friend"
        if self.source not in ("friend",) + EXPIRABLE_SOURCES:
            raise ValueError(f"SOURCE: {self.source} is none of friend, lobby, pool, swiss, arena")
        self.arena_berserkable = not environ.get("ARENA_NO_BERSERK")
        self.opp_berserks = bool(environ.get("OPPONENT_BERSERKS"))
        next_pairing = environ.get("NEXT_PAIRING")
        self.next_pairing = float(next_pairing) if next_pairing else None
        first_move = environ.get("FIRST_MOVE")
        self.first_move = float(first_move) if first_move else None
        self.ai_level = None
        self.pair_after = float(environ.get("PAIR_AFTER") or 2)
        # Opp's rematch offer after a game against it ends, as lila's
        # RematchOffer, while it stands.
        rematch = (environ.get("OPPONENT_REMATCH") or "").split(":")
        self.rematch_after = float(rematch[0]) if rematch[0] else None
        self.rematch_withdraw = float(rematch[1]) if len(rematch) > 1 and rematch[1] else None
        self.rematch_offer = None
        # RATED: the rating steps for a win, a loss and a draw, and the
        # player's ratings, which rated games move.
        rated = environ.get("RATED")
        steps = [int(step) for step in rated.split(",")] if rated and "," in rated else [8, -8, 0]
        if len(steps) != 3:
            raise ValueError(f"RATED: {rated} is not WIN,LOSS,DRAW")
        self.rating_steps = dict(zip(("win", "loss", "draw"), steps))
        self.rated_by_default = bool(rated)
        self.rated = self.rated_by_default
        self.perfs = json.loads(json.dumps(ROUTES["GET /api/account"]["perfs"]))
        cut = environ.get("CHALLENGE_CUT_AFTER")
        self.challenge_cut_after = float(cut) if cut else None
        # The game's clock in seconds, start+increment as Lichess writes it,
        # or days per move.
        clock = environ.get("CLOCK") or "600+0"
        if clock.endswith("d"):
            self.days, self.limit, self.increment = int(clock[:-1]), None, 0
            self.clock_terms, self.speed = time_control({"days": [str(self.days)]})
            start_ms = self.days * 86_400_000
        else:
            limit, _, increment = clock.partition("+")
            self.days, self.limit, self.increment = None, int(limit), int(increment or 0)
            self.clock_terms, self.speed = time_control({"clock.limit": [str(self.limit)],
                                                         "clock.increment": [str(self.increment)]})
            # Ten seconds used, as if a move or two had gone by.
            start_ms = self.limit * 1000 - min(10_000, self.limit * 100)
        self.start_ms = start_ms
        self.fresh()
        # The side the player has in the game the run starts with.
        color = environ.get("PLAYER_COLOR") or "white"
        if color not in ("white", "black"):
            raise ValueError(f"PLAYER_COLOR: {color} is neither white nor black")
        if self.started:
            self.me = chess.BLACK if color == "black" else chess.WHITE
        if self.days and self.started:
            self.start_turn()
        resigns = environ.get("OPPONENT_RESIGNS")
        self.resigns_at = int(resigns) if resigns else None
        self.challenge_answer = environ.get("CHALLENGE_ANSWER") or "accept"
        if self.challenge_answer not in ("accept", "decline"):
            raise ValueError(f"CHALLENGE_ANSWER: {self.challenge_answer} is neither accept nor decline")
        # The challenges the player sent that wait for an answer, and those
        # the player withdrew (by id), and whether the seek was withdrawn.
        self.outgoing = []
        self.withdrawn = set()
        # Every challenge answered or withdrawn, by id, with its status.
        self.settled = {}
        self.challenges_sent = 0
        # Opp's challenge to the player while it waits for an answer.
        incoming = environ.get("INCOMING") or ""
        incoming_after = float(environ.get("INCOMING_AFTER") or 0)
        self.incoming = self.incoming_challenge() if incoming and incoming_after <= 0 else None
        if incoming and incoming_after > 0:
            arrival = threading.Timer(incoming_after, self.send_incoming)
            arrival.daemon = True
            arrival.start()
        if incoming and incoming != "stay":
            withdrawal = threading.Timer(max(incoming_after, 0) + float(incoming), self.withdraw_incoming)
            withdrawal.daemon = True
            withdrawal.start()
        self.seek_withdrawn = threading.Event()
        if self.started:
            self.schedule_expiry()
            self.opens_as_black()

    def fresh(self):
        """A game's own state as it begins (lock held): the board, the
        clocks, the player room, and what Opp says and offers at which ply."""
        environ = self.environ
        # The player's colour; Opp has the other. start() sets it from what
        # was asked.
        self.me = chess.WHITE
        self.board = self.start_board()
        self.moves = []
        # The player's rating change once a rated game is over.
        self.rating_diff = None
        # Each move's side's time left after it, in centiseconds (the export's clocks).
        self.clock_log = []
        self.flags = {"wdraw": False, "wtakeback": False, "bdraw": False, "btakeback": False}
        self.status = "started"
        self.winner = None
        # When the last move was made, or the game began (lila's movedAt),
        # and whether the clocks have run (lila's clock starts at ply 2 and
        # runs on through a takeback).
        self.moved_at = time.monotonic()
        self.clocks_ran = False
        # Which sides went berserk (Clock.Player.berserk).
        self.berserked = {chess.WHITE: False, chess.BLACK: False}
        self.departed = False
        # When Opp left (time.monotonic()), and whether Opp has left this game.
        self.departed_at = None
        self.left = False
        self.answers = [answer.strip() for answer in (environ.get("TAKEBACK_ANSWERS") or "no,yes").split(",")]
        self.offers = {}
        for offer in (environ.get("OPPONENT_OFFERS") or "").split(","):
            if offer.strip():
                ply, kind = offer.strip().split(":")
                if kind not in ("draw", "takeback"):
                    raise ValueError(f"OPPONENT_OFFERS: {kind} is neither draw nor takeback")
                self.offers[int(ply)] = kind
        self.sayings = {}
        for saying in (environ.get("OPPONENT_SAYS") or "").split(";"):
            if saying.strip():
                ply, text = saying.split(":", 1)
                self.sayings[int(ply)] = text.strip()
        # Opp's lines typed mid-game, each so many seconds after the board
        # stream first opens.
        self.sayings_during = []
        for saying in (environ.get("OPPONENT_SAYS_DURING") or "").split(";"):
            if saying.strip():
                seconds, text = saying.split(":", 1)
                self.sayings_during.append((float(seconds), text.strip()))
        # Opp's lines typed after the end, each so many seconds after it.
        self.sayings_after = []
        for saying in (environ.get("OPPONENT_SAYS_AFTER") or "").split(";"):
            if saying.strip():
                seconds, text = saying.split(":", 1)
                self.sayings_after.append((float(seconds), text.strip()))
        # The player room as lila keeps it: {"text", "user"} with the
        # author's user ID, oldest first.
        self.chat_log = []
        # Each side's time as of the start of its turn, and when the clock
        # of the side to move started (None while the clocks stand).
        self.times = {chess.WHITE: self.start_ms, chess.BLACK: self.start_ms}
        self.turn_began = None
        self.scripted = [move.strip() for move in (environ.get("OPPONENT_MOVES") or "").split(",") if move.strip()]

    def can_start(self):
        """Whether another game can start now (lock held): none has, or the
        last is over and GAMES leaves one to play."""
        return not self.started or (self.status != "started" and self.games_left > 0)

    def roll_over(self):
        """Keeps the game that is over as lila keeps it, under its ID, and
        readies the next (lock held)."""
        self.past[self.id] = {
            "full": self.game_full(), "export": self.export(), "row": self.history_row(),
            "chat_log": self.chat_log,
            "public": dict(self.public_game(), status={"id": STATUS_IDS.get(self.status, 30), "name": self.status})}
        self.games_left -= 1
        self.created_at += 3_600_000
        # Its streams are its own: what the next game sends reaches none.
        self.streams[BOARD_STREAM] = []
        self.streams[PUBLIC_STREAM] = []
        self.board_ends = {}
        self.fresh()

    @property
    def opp(self):
        return not self.me

    @staticmethod
    def side(color):
        """A colour as lila's JSON names it."""
        return "white" if color == chess.WHITE else "black"

    def flag(self, color, kind):
        """lila's offer flag for a side: wdraw, btakeback and so on."""
        return self.side(color)[0] + kind

    def says_as(self, color, text):
        """lila's system line for a side's offer or answer, such as "White
        offers draw" (lock held)."""
        self.system_says(f"{self.side(color).title()} {text}")

    def player_moves(self):
        """How many moves the player has made."""
        return (len(self.moves) + (self.me == chess.WHITE)) // 2

    def start_board(self):
        # A Chess960 board lists and takes a castle as the king onto its rook.
        return chess.Board(self.initial_fen or chess.STARTING_FEN, chess960=self.chess960)

    def variant(self):
        """The variant as lila's game and challenge JSON name it."""
        if self.chess960:
            return {"key": "chess960", "name": "Chess960"}
        if self.initial_fen:
            return {"key": "fromPosition", "name": "From Position"}
        return {"key": "standard", "name": "Standard"}

    # Lines, as the Board API streams them.
    def state_line(self):
        line = {"type": "gameState", "moves": " ".join(self.moves), "wtime": self.time_left(chess.WHITE),
                "btime": self.time_left(chess.BLACK), "winc": self.increment * 1000, "binc": self.increment * 1000,
                "status": self.status}
        line.update({flag: True for flag, on in self.flags.items() if on})
        if self.winner:
            line["winner"] = self.winner
        if self.expirable():
            # lila's JsonView.expiration.
            line["expiration"] = {"idleMillis": round((time.monotonic() - self.moved_at) * 1000),
                                  "millisToMove": self.first_move_ms()}
        return line

    def expirable(self):
        """lila's Game.expirable (lock held): before each side has moved, in a
        game paired by a seek or a pool, against no computer, with a clock
        that has not started."""
        return (self.started and self.status == "started" and len(self.moves) < 2 and not self.clocks_ran
                and self.source in EXPIRABLE_SOURCES and not self.ai_level and self.limit is not None)

    def first_move_ms(self):
        """lila's timeForFirstMove, or FIRST_MOVE."""
        if self.first_move is not None:
            return round(self.first_move * 1000)
        if self.source == "arena":
            seconds = ARENA_FIRST_MOVE_SECONDS.get(self.speed, 30)
        else:
            seconds = FIRST_MOVE_SECONDS.get(self.speed, 35)
        return (seconds * 3 // 2 if self.chess960 else seconds) * 1000

    def schedule_expiry(self):
        """lila's ScheduleExpiration: a look a second after the first-move
        deadline, set at the start and after each move."""
        if self.expirable():
            left = self.first_move_ms() / 1000 - (time.monotonic() - self.moved_at)
            check = threading.Timer(max(0, left) + 1, self.no_start, (self.id, self.moved_at))
            check.daemon = True
            check.start()

    def no_start(self, game_id, moved_at):
        """lila's NoStart: with the deadline passed and the side to move still
        not moved (lila's playerWhoDidNotMove), the game is aborted, or, in an
        arena or under noAbort, lost by that side (Finisher.noStart)."""
        with self.lock:
            if game_id != self.id or moved_at != self.moved_at or not self.expirable():
                return
            if (time.monotonic() - self.moved_at) * 1000 < self.first_move_ms():
                return
            culprit = self.board.turn
            if self.source == "swiss":
                # lila starts the clock instead, and tells the stream nothing.
                self.clocks_ran = True
                self.start_turn()
                print(f"{self.side(culprit)} missed the first-move deadline: the clock starts", flush=True)
                return
            if "noAbort" in self.rules or self.source == "arena":
                self.finish("noStart", self.side(not culprit))
            else:
                self.system_says("Game aborted by server")
                self.finish("aborted")
            self.push_state()
            print(f"{self.side(culprit)} missed the first-move deadline: {self.status}", flush=True)

    def terms(self, clock):
        """The clock as gameFull or the export writes it, or lila's
        daysPerTurn in its place."""
        return {"daysPerTurn": self.days} if self.days else {"clock": clock}

    def perf_key(self, speed=None, chess960=None):
        """lila's PerfKey: the variant's own perf for Chess960, at any speed,
        and the speed's for standard and From Position games."""
        chess960 = self.chess960 if chess960 is None else chess960
        return "chess960" if chess960 else speed or self.speed

    def rating(self, perf_key):
        """The player's rating in that perf now (lock held)."""
        return self.perfs.get(perf_key, NEW_PERF)["rating"]

    def my_rating(self):
        """The player's rating in the game's perf as the game began (lock
        held)."""
        return self.rating(self.perf_key()) - (self.rating_diff or 0)

    def account(self):
        """GET /api/account, with the ratings rated games have moved."""
        with self.lock:
            return dict(ROUTES["GET /api/account"], perfs=json.loads(json.dumps(self.perfs)))

    def game_full(self):
        return {"type": "gameFull", "id": self.id, "rated": self.rated, "variant": self.variant(),
                "speed": self.speed, "perf": {"name": PERF_NAMES[self.perf_key()]}, "createdAt": self.created_at,
                **self.terms(self.limit and {"initial": self.limit * 1000, "increment": self.increment * 1000}),
                self.side(self.me): {"id": "me", "name": "Me", "rating": self.my_rating()},
                self.side(self.opp): self.opponent(),
                "initialFen": self.initial_fen or "startpos", "state": self.state_line(),
                **({"tournamentId": ARENA_ID} if self.source == "arena" else {})}

    def opponent(self):
        """Opp as gameFull names it: Opp, or the computer at its level."""
        return {"aiLevel": self.ai_level} if self.ai_level else {"id": "opp", "name": "Opp", "rating": 1580}

    def export(self):
        board = self.start_board()
        sans = []
        for uci in self.moves:
            move = chess.Move.from_uci(uci)
            sans.append(board.san(move))
            board.push(move)
        them = ({"aiLevel": self.ai_level} if self.ai_level
                else {"user": {"name": "Opp", "id": "opp"}, "rating": 1580})
        me = {"user": {"name": "Me", "id": "me"}, "rating": self.my_rating()}
        if self.rating_diff is not None:
            me["ratingDiff"], them["ratingDiff"] = self.rating_diff, -self.rating_diff
        game = {"id": self.id, "rated": self.rated, "variant": self.variant()["key"], "speed": self.speed,
                "perf": self.perf_key(), "createdAt": self.created_at, "status": self.status, "source": self.source,
                "players": {self.side(self.me): me, self.side(self.opp): them},
                "moves": " ".join(sans), **self.terms(self.limit and {
                    "initial": self.limit, "increment": self.increment,
                    "totalTime": self.limit + 40 * self.increment})}
        if self.initial_fen:
            game["initialFen"] = self.initial_fen
        if self.winner:
            game["winner"] = self.winner
        if self.limit and self.clock_log:
            game["clocks"] = list(self.clock_log)
        if self.analysed and self.moves:
            game["analysis"], summaries = self.analysis()
            for side, summary in summaries.items():
                game["players"][side]["analysis"] = summary
        return game

    def analysis(self):
        """lila's per-ply analysis for ANALYSIS (lock held), and each side's
        summary as lila's players carry it: its judgments counted and its
        average centipawn loss (no accuracy, lila's own formula)."""
        board = self.start_board()
        before, lines = position_score(board), []
        summaries = {side: {"inaccuracy": 0, "mistake": 0, "blunder": 0, "acpl": 0} for side in ("white", "black")}
        losses = {"white": [], "black": []}
        for uci in self.moves:
            best = ranked_moves(board)[0]
            best_san, side = board.san(best), 1 if board.turn == chess.WHITE else -1
            name_of_side = "white" if side == 1 else "black"
            board.push(chess.Move.from_uci(uci))
            after = position_score(board)
            line = {"eval": after}
            losses[name_of_side].append(min(1000, max(0, side * (before - after))))
            lost = winning_chances(side * before) - winning_chances(side * after)
            name = "Blunder" if lost >= 0.3 else "Mistake" if lost >= 0.2 else "Inaccuracy" if lost >= 0.1 else None
            if name and best.uci() != uci:
                line.update({"best": best.uci(), "variation": best_san,
                             "judgment": {"name": name, "comment": f"{name}. {best_san} was best."}})
                summaries[name_of_side][name.lower()] += 1
            lines.append(line)
            before = after
        for side, lost in losses.items():
            summaries[side]["acpl"] = round(sum(lost) / len(lost)) if lost else 0
        return lines, summaries

    def history(self, query):
        """The account's finished games for GET /api/games/user (lock held),
        as lila's ndjson export lists them, its filters applied."""
        rows = [] if not self.started or self.status == "started" else [self.history_row()]
        rows += [past["row"] for past in reversed(list(self.past.values()))]
        # lila's Query.finished, unless ongoing games are asked for: from
        # mate on, so no aborted game is listed.
        if query.get("ongoing", ["false"])[0] != "true":
            rows = [row for row in rows if STATUS_IDS.get(row["status"], 30) >= STATUS_IDS["mate"]]
        if "rated" in query:
            rows = [row for row in rows if row["rated"] == (query["rated"][0] == "true")]
        if "color" in query:
            rows = [row for row in rows
                    if row["players"].get(query["color"][0], {}).get("user", {}).get("id") == "me"]
        if "until" in query:
            rows = [row for row in rows if row["createdAt"] < int(query["until"][0])]
        # As lila's user games export: clocks, analysis and the players'
        # summaries of it only when asked for.
        asked = {flag for flag in ("clocks", "evals", "accuracy") if query.get(flag, ["false"])[0] == "true"}
        listed = []
        for row in rows:
            row = {key: value for key, value in row.items()
                   if not (key == "clocks" and "clocks" not in asked or key == "analysis" and "evals" not in asked)}
            if not asked & {"evals", "accuracy"}:
                row["players"] = {side: {key: value for key, value in player.items() if key != "analysis"}
                                  for side, player in row["players"].items()}
            listed.append(row)
        return listed

    def history_row(self):
        """The game over as the history lists it (lock held)."""
        return dict(self.export(), lastMoveAt=self.created_at + 60_000 * max(1, len(self.moves)),
                    lastFen=self.board.fen())

    def public_game(self):
        return {"id": self.id, "rated": self.rated, "variant": {"key": self.variant()["key"]}, "speed": self.speed,
                "perf": self.perf_key(),
                "source": self.source, "status": {"id": 20, "name": "started"}, "rules": self.rules}

    def playing(self):
        if not self.started or self.status != "started":
            return {"nowPlaying": []}
        return {"nowPlaying": [self.listed()]}

    def listed(self):
        """The game as nowPlaying and gameStart list it."""
        opponent = ({"id": None, "username": f"A.I. level {self.ai_level}", "ai": self.ai_level} if self.ai_level
                    else {"id": "opp", "username": "Opp", "rating": 1580,
                          **({"ratingDiff": -self.rating_diff} if self.rating_diff is not None else {})})
        return {
            "gameId": self.id, "fullId": self.id + "abcd", "color": self.side(self.me), "fen": self.board.fen(),
            "hasMoved": bool(self.moves), "isMyTurn": self.board.turn == self.me,
            "lastMove": self.moves[-1] if self.moves else "", "perf": self.perf_key(), "speed": self.speed,
            "rated": self.rated, "secondsLeft": self.time_left(self.me) // 1000, "source": self.source,
            "variant": self.variant(), "opponent": opponent, "rating": self.my_rating(),
            **({"ratingDiff": self.rating_diff} if self.rating_diff is not None else {}),
            # lila's ownerPreview names a Swiss game's tournament.
            **({"swissId": SWISS_ID} if self.source == "swiss" else {}),
            **({"tournamentId": ARENA_ID} if self.source == "arena" else {})}

    def start(self, source, ai_level=None, game_id=None, color="white", rated=False):
        """Starts the game as New game asked, announced on the event stream:
        on the ID given (an accepted challenge's), or StandIn and its number
        in the run, so no two games share one; with the player on the side
        asked (White if Lichess was left to pick), and Opp's first move
        coming once the player has Black."""
        with self.lock:
            if self.started:
                self.roll_over()
            game_id = game_id or f"StandIn{len(self.past) + 1}"
            self.started, self.source, self.ai_level, self.id = True, source, ai_level, game_id
            self.rated = bool(rated) and not ai_level
            # Opp's rematch offer goes with any game begun otherwise (its ID
            # would be the next game's).
            self.rematch_offer = None
            self.me = chess.BLACK if color == "black" else chess.WHITE
            if self.days:
                self.start_turn()
            self.push(EVENT_STREAM, {"type": "gameStart", "game": dict(
                self.listed(), id=self.id, compat={"board": True, "bot": False},
                status={"id": 20, "name": "started"})})
            self.moved_at = time.monotonic()
            self.schedule_expiry()
        print(f"game starts from {source}" + (f" against level {ai_level}" if ai_level else "") +
              f", the player {self.side(self.me)}", flush=True)
        self.opens_as_black()

    def opens_as_black(self):
        """Opp's first move, when the player has Black."""
        if self.me == chess.BLACK:
            threading.Thread(target=self.opponent_reply, daemon=True).start()

    def challenge(self, username, form):
        """A challenge from the player, as lila's challenge JSON, with the
        terms the form asked for."""
        self.challenges_sent += 1
        terms, speed = time_control(form)
        color = asked_color(form)
        variant = form.get("variant", ["standard"])[0]
        variant = variant if variant in VARIANT_NAMES else "standard"
        perf_key = self.perf_key(speed, variant == "chess960")
        return {"id": f"Chal{self.challenges_sent:04d}", "url": "http://127.0.0.1/challenge",
                "status": "created", "challenger": {"id": "me", "name": "Me", "rating": self.rating(perf_key)},
                "destUser": {"id": username.lower(), "name": username, "rating": 1580},
                "variant": {"key": variant, "name": VARIANT_NAMES[variant]}, "rated": form.get("rated") == ["true"],
                "speed": speed, "timeControl": terms, "color": color, "finalColor": "black" if color == "black" else "white",
                "perf": {"name": PERF_NAMES[perf_key]}}

    def incoming_challenge(self):
        """Opp's challenge to the player, as lila's challenge JSON, on the
        game's clock, with Opp taking Black."""
        return {"id": "Invite01", "url": "http://127.0.0.1/Invite01", "status": "created",
                "challenger": {"id": "opp", "name": "Opp", "rating": 1580, "online": True},
                "destUser": {"id": "me", "name": "Me", "rating": self.rating(self.perf_key()), "online": True},
                "variant": self.variant(), "rated": self.rated_by_default, "speed": self.speed,
                "timeControl": self.clock_terms, "color": "black", "finalColor": "black",
                "perf": {"name": PERF_NAMES[self.perf_key()]}, "direction": "in",
                **({"initialFen": self.initial_fen} if self.variant()["key"] == "fromPosition" else {})}

    def settle_incoming(self, challenge, answer, form):
        """Opp's challenge answered (lock held): no longer waiting. lila
        tells both players of a decline on their event streams (EventStream's
        isMyChallenge takes the challenged player too)."""
        self.incoming = None
        if answer == "accept":
            self.settled[challenge["id"]] = dict(challenge, status="accepted")
            return
        key = form.get("reason", ["generic"])[0]
        declined = dict(challenge, status="declined", declineReasonKey=key,
                        **({"declineReason": DECLINE_REASONS[key]} if key in DECLINE_REASONS else {}))
        self.settled[challenge["id"]] = declined
        self.push(EVENT_STREAM, {"type": "challengeDeclined", "challenge": declined})

    def carry_answer(self, challenge_id, answer, form):
        """The game an accept starts, or the decline's log line."""
        if answer == "decline":
            print(f"challenge {challenge_id} declined: {form.get('reason', ['generic'])[0]}", flush=True)
        else:
            print(f"challenge {challenge_id} accepted", flush=True)
            self.start("friend", game_id=challenge_id, rated=self.rated_by_default)

    def answer_late(self, challenge_id, answer, form):
        """A lost answer carried out, if Opp's challenge still waits."""
        with self.lock:
            challenge = self.incoming if self.incoming and self.incoming["id"] == challenge_id else None
            if challenge is None or (answer == "accept" and not self.can_start()):
                print(f"lost {answer} of challenge {challenge_id} found nothing to answer", flush=True)
                return
            self.settle_incoming(challenge, answer, form)
        self.carry_answer(challenge_id, answer, form)

    def cancel_sent(self, challenge_id):
        """The player's challenge withdrawn (lock held), as lila's cancel:
        False if it no longer waits."""
        sent = [challenge for challenge in self.outgoing if challenge["id"] == challenge_id]
        if not sent:
            return False
        self.withdrawn.add(challenge_id)
        self.outgoing.remove(sent[0])
        self.settled[challenge_id] = dict(sent[0], status="canceled")
        self.push(EVENT_STREAM, {"type": "challengeCanceled", "challenge": dict(sent[0], status="canceled")})
        return True

    def cancel_late(self, challenge_id):
        """A lost cancel carried out, if the challenge still waits."""
        with self.lock:
            canceled = self.cancel_sent(challenge_id)
        print(f"challenge {challenge_id} canceled" if canceled
              else f"lost cancel of challenge {challenge_id} found nothing to cancel", flush=True)

    def offer_rematch(self, game_id):
        """Opp's rematch offer for the game over, as lila's EventStream makes
        one up from its rematch cache: a challenge on the next game's ID,
        with the sides swapped, sent on the event stream only."""
        with self.lock:
            if self.id != game_id or self.status == "started":
                return
            offer_id = f"StandIn{len(self.past) + 2}"
            self.rematch_offer = {
                "id": offer_id, "url": f"http://127.0.0.1/{offer_id}", "status": "created",
                "challenger": {"id": "opp", "name": "Opp", "rating": 1580, "online": True},
                "destUser": {"id": "me", "name": "Me", "rating": self.rating(self.perf_key()), "online": True},
                "variant": self.variant(), "rated": self.rated, "speed": self.speed,
                "timeControl": self.clock_terms, "color": self.side(self.me), "finalColor": self.side(self.me),
                "perf": {"name": PERF_NAMES[self.perf_key()]}, "direction": "in", "rematchOf": game_id,
                **({"initialFen": self.initial_fen} if self.variant()["key"] == "fromPosition" else {})}
            self.push(EVENT_STREAM, {"type": "challenge", "challenge": self.rematch_offer,
                                     "compat": {"bot": False, "board": True}})
        print(f"Opp offers a rematch of {game_id}: {offer_id}", flush=True)
        if self.rematch_withdraw is not None:
            withdrawal = threading.Timer(self.rematch_withdraw, self.withdraw_rematch, (offer_id,))
            withdrawal.daemon = True
            withdrawal.start()

    def withdraw_rematch(self, offer_id):
        """Opp takes its offer back: gone, with no event (lila's Rematcher.no
        drops it before EventStream looks it up)."""
        with self.lock:
            if not self.rematch_offer or self.rematch_offer["id"] != offer_id:
                return
            self.rematch_offer = None
        print(f"Opp withdraws its rematch offer {offer_id}", flush=True)

    def answer_rematch(self, offer_id, answer):
        """The player's answer to Opp's rematch offer, as lila's
        rematchAccept and rematchDecline: None if no such offer stands, else
        whether it was taken (False: one game at a time, GAMES per run)."""
        with self.lock:
            if not self.rematch_offer or self.rematch_offer["id"] != offer_id:
                return None
            if answer == "accept" and not self.can_start():
                return False
            rated, self.rematch_offer = self.rematch_offer["rated"], None
            color = self.side(not self.me)
        print(f"rematch {offer_id} {'accepted' if answer == 'accept' else 'declined'}", flush=True)
        if answer == "accept":
            self.start(self.source, game_id=offer_id, color=color, rated=rated)
        return True

    def send_incoming(self):
        """Opp challenges the player while the event stream is open."""
        with self.lock:
            if self.incoming is not None:
                return
            self.incoming = self.incoming_challenge()
            self.push(EVENT_STREAM, {"type": "challenge", "challenge": self.incoming,
                                     "compat": {"bot": False, "board": True}})
        print(f"Opp challenges the player: {self.incoming['id']}", flush=True)

    def withdraw_incoming(self):
        with self.lock:
            challenge, self.incoming = self.incoming, None
            if challenge is None:
                return
            self.settled[challenge["id"]] = dict(challenge, status="canceled")
            self.push(EVENT_STREAM, {"type": "challengeCanceled", "challenge": dict(challenge, status="canceled")})
        print(f"Opp withdraws challenge {challenge['id']}", flush=True)

    def push(self, path, line):
        data = (json.dumps(line) + "\n").encode()
        for writer in list(self.streams[path]):
            writer(data)

    def push_state(self):
        self.push(BOARD_STREAM, self.state_line())
        if self.status != "started":
            for writer in list(self.streams[BOARD_STREAM]):
                self.end_board_stream(writer)

    def end_board_stream(self, writer):
        """Ends a board stream (lock held), as lila's GameStateStream stops
        once it has sent the final state: nothing more reaches it."""
        if writer in self.streams[BOARD_STREAM]:
            self.streams[BOARD_STREAM].remove(writer)
        end = self.board_ends.pop(writer, None)
        if end:
            end()

    @staticmethod
    def chat_line(username, text, room="player"):
        return {"type": "chatLine", "room": room, "username": username, "text": text}

    def keep_line(self, username, text):
        """A player-room line kept as lila's chat keeps it (lock held)."""
        self.chat_log.append({"text": text, "user": username.lower()})
        del self.chat_log[:-CHAT_KEPT]

    def opp_says(self, text):
        """Opp's line (lock held): kept, and shown on any open board stream."""
        self.keep_line("Opp", text)
        self.push(BOARD_STREAM, self.chat_line("Opp", text))

    def system_says(self, text):
        """lila's persistent system line (lock held): the "lichess" account's
        line in the player room, kept and shown on the stream as any other
        (Messenger.system; takeback offers and rematch lines are volatile and
        go to the spectators' chat only)."""
        self.keep_line("lichess", text)
        self.push(BOARD_STREAM, self.chat_line("lichess", text))

    def say_after(self, text, game_id):
        """Opp's line typed after the end: kept, as lila's chat goes on, but
        no board stream is open to show it; in its own game's room, if
        another game has begun since."""
        with self.lock:
            if game_id == self.id:
                self.opp_says(text)
            else:
                past = self.past[game_id]["chat_log"]
                past.append({"text": text, "user": "opp"})
                del past[:-CHAT_KEPT]
        print(f"Opp says {text!r} after the end of {game_id}", flush=True)

    def say_during(self, text, game_id):
        """Opp's line typed mid-game, between moves: shown on the board
        stream, unless its game is over or another has begun."""
        with self.lock:
            if game_id != self.id or self.status != "started":
                print(f"Opp no longer says {text!r}: its game is over", flush=True)
                return
            self.opp_says(text)
        print(f"Opp says {text!r} mid-game", flush=True)

    def say(self, text, room):
        """The player's chat line, echoed on the board stream as lila does,
        unless lila's flood rule drops it: then it is never published."""
        with self.lock:
            taken = self.flood.allow(text)
            if taken:
                if room == "player":
                    self.keep_line("Me", text)
                self.push(BOARD_STREAM, self.chat_line("Me", text, room))
        if taken:
            print(f"player says {text!r} in the {room} room", flush=True)
        else:
            print(f"player's {text!r} is dropped as a flood, as lila drops it", flush=True)

    def claimable(self):
        """lila's Game.forceResignable and RoundGame.forceDrawable, the abort
        window aside: a clock, no computer, no noClaimWin rule."""
        return (self.limit is not None and not self.ai_level and "noClaimWin" not in self.rules
                and self.source != "swiss")

    def early_draw_refused(self):
        return "noEarlyDraw" in self.rules and len(self.moves) < EARLY_DRAW_PLIES

    def swiss_prevents_draw(self):
        """lila's Game.swissPreventsDraw."""
        return self.source == "swiss" and len(self.moves) < SWISS_DRAW_PLIES

    def finish(self, status, winner=None):
        # lila's Game.finish keeps a standing offer on the final frame: the
        # flag is how an agreed draw is told from any other.
        self.status = status
        self.winner = winner
        self.charge(increment=False)
        if self.rated and status != "aborted":
            result = "draw" if not winner else "win" if winner == self.side(self.me) else "loss"
            self.rating_diff = self.rating_steps[result]
            perf = self.perfs.setdefault(self.perf_key(), dict(NEW_PERF))
            perf["rating"] += self.rating_diff
            perf["games"] += 1
        # lila's FinishGame, on the event stream as gameFinish.
        self.push(EVENT_STREAM, {"type": "gameFinish", "game": dict(
            self.listed(), id=self.id, compat={"board": True, "bot": False}, isMyTurn=False,
            status={"id": STATUS_IDS.get(status, 30), "name": status}, **({"winner": winner} if winner else {}))})
        if self.rematch_after is not None and not self.ai_level and self.source not in MANDATORY_SOURCES:
            offer = threading.Timer(self.rematch_after, self.offer_rematch, (self.id,))
            offer.daemon = True
            offer.start()
        if self.next_pairing is not None and self.source in MANDATORY_SOURCES and self.games_left > 0:
            pairing = threading.Timer(self.next_pairing, self.pair_next, (self.id,))
            pairing.daemon = True
            pairing.start()
        for seconds, text in self.sayings_after:
            later = threading.Timer(seconds, self.say_after, (text, self.id))
            later.daemon = True
            later.start()
        self.sayings_after = []

    def pair_next(self, finished_id):
        """The event's next game (NEXT_PAIRING), unless another began since
        the game over or no game is left to play."""
        with self.lock:
            if self.id != finished_id or not self.can_start():
                return
            source, color = self.source, "white" if self.me == chess.BLACK else "black"
            print(f"the {source} pairs the next game, the player with {color}", flush=True)
        self.start(source, color=color)

    # The clocks (lock held).
    def time_left(self, color):
        """The side's time in ms as Lichess reports it now."""
        left = self.times[color]
        if self.turn_began is not None and self.board.turn == color:
            left -= (time.monotonic() - self.turn_began) * 1000
        return max(0, round(left))

    def charge(self, increment=True):
        """Charges the side to move for its turn, before its move, with the
        increment once the clocks run."""
        if self.turn_began is not None:
            mover = self.board.turn
            if self.days and increment:
                # lila's CorrespondenceClock gives each move the full days.
                self.times[mover] = self.days * 86_400_000
            else:
                given = self.increment * 1000 if increment and not self.berserked[mover] else 0
                self.times[mover] = self.time_left(mover) + given
            self.turn_began = None

    def start_turn(self):
        """After a move or takeback: the side to move's clock runs once each
        side has moved (lila's clock starts at ply 2, or at a Swiss game's
        first-move deadline, and runs on through a takeback), a
        correspondence clock from the start, until its flag falls."""
        self.clocks_ran = self.clocks_ran or len(self.moves) >= 2
        running = self.status == "started" and (self.clocks_ran or bool(self.days))
        self.turn_began = time.monotonic() if running else None
        if running:
            flag = threading.Timer(self.times[self.board.turn] / 1000, self.flag_falls,
                                   (self.board.turn, self.turn_began))
            flag.daemon = True
            flag.start()

    def berserkable(self):
        """lila's Game.berserkable: an arena's game still in its opening
        with a clock that has time to halve (Clock.Config.berserkable)."""
        return (self.source == "arena" and self.status == "started" and len(self.moves) < 2
                and self.limit is not None and (self.limit > 0 or self.increment == 0))

    def berserk(self, color):
        """lila's berserk (lock held): BotPlayer answers by Game.berserkable
        alone, and the round takes the penalty from the side's clock and
        its increment (Clock.goBerserk) once, streaming nothing. Returns
        the refusal, or None."""
        if not self.berserkable():
            return "Cannot berserk"
        if not self.berserked[color]:
            self.berserked[color] = True
            penalty = 0 if self.limit < 40 * self.increment else self.limit * 1000 // 2
            self.times[color] -= penalty
            print(f"{self.side(color)} goes berserk: {penalty} ms off", flush=True)
        return None

    def add_time(self, seconds):
        """lila's apiAddTime (lock held), which forces Moretimer past the
        players' preferences and noGiveTime: refused unless the game is on
        and timed. On a clock Opp gets 5 to 60 s, lila's notice ("Black + 15
        seconds", volatile: in the player room on the stream, never kept, so
        no chat read finds it) and the new times on the stream
        (BoardMoretime). On a correspondence clock lila says "Black gets more
        time" and restarts the turn's clock, with no new state on the stream.
        Returns the refusal, or None."""
        if self.status != "started" or not (self.limit or self.days) or self.source in MANDATORY_SOURCES:
            # Moretimer.isAllowedIn: canTakebackOrAddTime, which a
            # tournament's game is not.
            return "This game doesn't allow giving time"
        name = self.side(self.opp).title()
        if self.days:
            self.push(BOARD_STREAM, self.chat_line("lichess", f"{name} gets more time"))
            if self.turn_began is not None:
                self.start_turn()
            print(f"player gives Opp more time: {name} gets more time", flush=True)
            return None
        given = min(60, max(5, seconds))
        if self.turn_began is not None and self.board.turn == self.opp:
            # Opp's running turn: what it has spent so far stays spent.
            self.charge(increment=False)
            self.times[self.opp] += given * 1000
            self.start_turn()
        else:
            self.times[self.opp] += given * 1000
        self.push(BOARD_STREAM, self.chat_line("lichess", f"{name} + {given} seconds"))
        self.push(BOARD_STREAM, self.state_line())
        print(f"player gives Opp {given} s", flush=True)
        return None

    def flag_falls(self, color, began):
        with self.lock:
            if self.status != "started" or self.turn_began != began:
                return
            self.finish("outoftime", "black" if color == chess.WHITE else "white")
            self.times[color] = 0
            self.push_state()
        print(f"{'player' if color == self.me else 'opponent'} runs out of time", flush=True)

    def finish_if_over(self):
        if self.board.is_checkmate():
            self.finish("mate", "white" if self.board.turn == chess.BLACK else "black")
        elif self.board.is_stalemate():
            self.finish("stalemate")
        elif self.board.halfmove_clock >= 100 or self.board.is_game_over(claim_draw=False):
            # scalachess's autoDraw: fifty moves without a capture or pawn
            # move (not FIDE's seventy-five), bare material, fivefold.
            self.finish("draw")

    def play(self, move):
        """Plays the player's move (lock held); returns what follows it."""
        self.charge()
        self.clock_log.append(round(self.times[self.board.turn] / 10))
        self.board.push(move)
        self.moves.append(move.uci())
        self.moved_at = time.monotonic()
        # A move declines what Opp offered.
        self.flags[self.flag(self.opp, "draw")] = self.flags[self.flag(self.opp, "takeback")] = False
        self.finish_if_over()
        self.start_turn()
        self.schedule_expiry()
        return self.after_player_move if self.status == "started" else None

    def play_late(self, move):
        with self.lock:
            if self.status != "started" or move not in self.board.legal_moves:
                return
            after = self.play(move)
            self.push_state()
        print(f"move {move.uci()} played, its answer lost", flush=True)
        if after:
            after()

    def act(self, command):
        """Carries out a game action (lock held): returns (refusal, after)."""
        mine, theirs = (lambda kind: self.flag(self.me, kind)), (lambda kind: self.flag(self.opp, kind))
        if command in ("draw/yes", "draw/true") and self.flags[theirs("draw")]:
            self.system_says("Draw offer accepted")
            self.finish("draw")
            print("player accepts the draw", flush=True)
            return None, None
        if command in ("draw/yes", "draw/true"):
            if self.swiss_prevents_draw():
                # lila's setDraw offers nothing while the game is not
                # drawable, and the route answers ok all the same.
                print("draw offer ignored: a Swiss game before ply 60", flush=True)
                return None, None
            if self.early_draw_refused():
                return REFUSED, None
            if self.board.is_repetition(3):
                # lila's Drawer.yes claims a threefold repetition at once.
                self.finish("draw")
                print("player claims threefold repetition", flush=True)
                return None, None
            if not self.flags[mine("draw")]:
                self.says_as(self.me, "offers draw")
            self.flags[mine("draw")] = True
            return None, None
        if command in ("draw/no", "draw/false"):
            # lila's Drawer.no withdraws the player's own offer, or declines
            # Opp's, which it says in the chat.
            if self.flags[theirs("draw")]:
                self.says_as(self.me, "declines draw")
            self.flags[mine("draw")] = self.flags[theirs("draw")] = False
            return None, None
        if command in ("takeback/yes", "takeback/true") and self.flags[theirs("takeback")]:
            # Back over Opp's move, which Opp then plays again.
            self.flags[theirs("takeback")] = False
            self.says_as(self.me, "accepts takeback")
            self.board.pop()
            self.moves.pop()
            self.clock_log.pop()
            self.start_turn()
            print(f"player accepts the takeback; moves now {' '.join(self.moves) or '-'}", flush=True)
            return None, self.after_player_move
        if command in ("takeback/yes", "takeback/true") and self.source in MANDATORY_SOURCES:
            # lila's setTakeback asks nothing in a mandatory game; ok all the same.
            print(f"takeback request ignored: a {self.source} game", flush=True)
            return None, None
        if command in ("takeback/yes", "takeback/true"):
            if not self.player_moves():
                return "No move to take back", None
            if self.ai_level:
                # lila's Takebacker asks the computer nothing: back to the
                # player's turn at once.
                self.take_back()
                self.says_as(self.opp, "accepts takeback")
                print(f"taken back against the computer; moves now {' '.join(self.moves) or '-'}", flush=True)
                return None, None
            self.flags[mine("takeback")] = True
            return None, lambda: threading.Thread(target=self.answer_takeback, daemon=True).start()
        if command in ("takeback/no", "takeback/false"):
            # As Takebacker.no: a withdrawal of the player's own proposal
            # leaves Opp nothing to answer.
            self.flags[mine("takeback")] = self.flags[theirs("takeback")] = False
            return None, None
        if command == "abort":
            # lila Game.abortableByUser: before each side has moved, outside
            # a tournament, without noAbort.
            if len(self.moves) >= 2 or self.source in MANDATORY_SOURCES or "noAbort" in self.rules:
                return "This game can no longer be aborted", None
            self.finish("aborted")
            return None, None
        if command == "resign":
            self.finish("resign", self.side(self.opp))
            return None, None
        # claim-victory or claim-draw, as lila's BotPlayer and round take
        # them: Game.forceResignable needs a clock and no computer, and the
        # opponent must be on move and gone past CLAIM_IN.
        victory = command == "claim-victory"
        claimable = self.claimable()
        long_gone = self.departed and time.monotonic() - self.departed_at >= self.claim_in
        if victory:
            if not claimable or self.board.turn == self.me:
                return "This is not the time to claim victory", None
            if not long_gone:
                return "You cannot claim victory in this game", None
            if self.board.has_insufficient_material(self.me):
                # ResignForce: no winner when the claimer cannot mate; the
                # game ends all the same and the claim is refused.
                self.finish("timeout")
                self.push_state()
                print("claimed victory ends the game drawn: the claimer cannot mate", flush=True)
                return "You cannot claim victory in this game", None
        else:
            if self.early_draw_refused() or self.swiss_prevents_draw():
                print("claim-draw refused: no draw before ply 60", flush=True)
                return "This is not the time to claim draw", None
            if not claimable or self.board.turn == self.me or not long_gone:
                return "You cannot claim draw in this game", None
        self.finish("timeout", self.side(self.me) if victory else None)
        print(f"game ends by {'claimed victory' if victory else 'claimed draw'}", flush=True)
        return None, None

    def act_late(self, command):
        with self.lock:
            if self.status != "started":
                return
            refusal, after = self.act(command)
            if refusal:
                print(f"{command} refused after its hang-up: {refusal}", flush=True)
                return
            self.push_state()
        print(f"{command} carried out, its answer lost", flush=True)
        if after:
            after()

    # The opponent.
    def after_player_move(self):
        if self.departed:
            return
        if self.leaves_after is not None and len(self.moves) >= self.leaves_after and not self.left:
            self.leave()
        else:
            threading.Thread(target=self.opponent_reply, daemon=True).start()

    def opponent_reply(self):
        time.sleep(self.reply_after)
        with self.lock:
            if self.status != "started" or self.board.turn != self.opp:
                return
            if self.resigns_at is not None and len(self.moves) >= self.resigns_at:
                # A line for this ply goes first, as a "gg" typed before
                # resigning; the stream then ends with the result.
                saying = self.sayings.pop(len(self.moves), None)
                if saying:
                    self.opp_says(saying)
                self.finish("resign", self.side(self.me))
                self.push_state()
                print("opponent resigns" + (f" after saying {saying!r}" if saying else ""), flush=True)
                return
            legal = list(self.board.legal_moves)
            scripted = self.scripted.pop(0) if self.scripted else None
            move = next((move for move in legal if move.uci() == scripted), None) or self.random.choice(legal)
            if scripted and move.uci() != scripted:
                print(f"opponent cannot play {scripted} here", flush=True)
            if self.opp_berserks and len(self.moves) < 2:
                self.berserk(self.opp)
            self.charge()
            self.clock_log.append(round(self.times[self.board.turn] / 10))
            self.board.push(move)
            self.moves.append(move.uci())
            self.moved_at = time.monotonic()
            self.flags[self.flag(self.me, "draw")] = False
            self.finish_if_over()
            self.start_turn()
            self.schedule_expiry()
            offer = self.offers.pop(len(self.moves), None) if self.status == "started" else None
            if offer and self.source in MANDATORY_SOURCES and (offer == "takeback" or self.swiss_prevents_draw()):
                offer = None
            if offer:
                self.flags[self.flag(self.opp, offer)] = True
                if offer == "draw":
                    self.says_as(self.opp, "offers draw")
            saying = self.sayings.pop(len(self.moves), None)
            # A move that ends the game ends the stream with it, so its line
            # goes first, typed just before the move; any other follows it.
            if saying and self.status != "started":
                self.opp_says(saying)
            self.push_state()
            if saying and self.status == "started":
                self.opp_says(saying)
            leaving = self.leaves_after is not None and len(self.moves) >= self.leaves_after and not self.left
        print(f"opponent plays {move.uci()}" + (f" and offers a {offer}" if offer else "") +
              (f" and says {saying!r}" if saying else ""), flush=True)
        if leaving:
            self.leave()

    def leave(self):
        with self.lock:
            if self.departed or self.left or self.status != "started" or self.ai_level:
                return
            self.departed, self.left, self.departed_at = True, True, time.monotonic()
            game_id = self.id
        threading.Thread(target=self.send_departures, args=(game_id,), daemon=True).start()
        if self.back_after is not None:
            back = threading.Timer(self.back_after, self.come_back, (game_id,))
            back.daemon = True
            back.start()

    def send_departures(self, game_id):
        while True:
            with self.lock:
                if self.id != game_id or self.status != "started" or not self.departed:
                    return
                # lila's round tick: the whole seconds left until the claim
                # (BoardGone), sent only while a claim could come
                # (forceResignableNow), and before then only while Opp's
                # clock outlasts the wait by over 3 s.
                millis = (self.departed_at + self.claim_in - time.monotonic()) * 1000
                left = max(0, int(millis / 1000))
                sent = self.claimable() and (millis <= 0 or self.time_left(self.opp) > millis + 3000)
                if sent:
                    self.push(BOARD_STREAM, {"type": "opponentGone", "gone": True, "claimWinInSeconds": left})
            print(f"opponent gone, claim in {left}" + ("" if sent else " (not sent)"), flush=True)
            time.sleep(self.gone_every)

    def come_back(self, game_id):
        """Opp back (OPPONENT_BACK): lila's setOnline publishes BoardGone with
        no seconds, opponentGone with gone false on the board stream, and Opp
        plays on."""
        with self.lock:
            if self.id != game_id or self.status != "started" or not self.departed:
                return
            self.departed = False
            self.push(BOARD_STREAM, {"type": "opponentGone", "gone": False})
            replying = self.board.turn == self.opp
        print("opponent is back", flush=True)
        if replying:
            threading.Thread(target=self.opponent_reply, daemon=True).start()

    def take_back(self):
        """Back to before the player's last move, Opp's reply included."""
        count = 2 if self.board.turn == self.me and len(self.moves) >= 2 else 1
        for _ in range(count):
            self.board.pop()
            self.moves.pop()
            self.clock_log.pop()
        self.start_turn()

    def answer_takeback(self):
        time.sleep(self.answer_after)
        with self.lock:
            if not self.flags[self.flag(self.me, "takeback")]:
                return
            answer = self.answers.pop(0) if self.answers else "no"
            self.flags[self.flag(self.me, "takeback")] = False
            if answer == "yes":
                self.take_back()
                self.says_as(self.opp, "accepts takeback")
            self.push_state()
        print(f"opponent answers takeback {answer}; moves now {' '.join(self.moves) or '-'}", flush=True)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    game = None

    def log_message(self, fmt, *args):
        print(f"{self.command} {self.path}", flush=True)

    def reply(self, status, body, headers=()):
        data = json.dumps(body).encode()
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def reply_export(self, export):
        """A game's export: lila's PGN when the Accept header asks for it (as
        Save PGN does), else its JSON (as Review's read does)."""
        if "application/x-chess-pgn" not in (self.headers.get("accept") or ""):
            return self.reply(200, export)
        data = export_pgn(export).encode()
        self.send_response(200)
        self.send_header("content-type", "application/x-chess-pgn; charset=utf-8")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def reply_lines(self, lines):
        data = "".join(json.dumps(line) + "\n" for line in lines).encode()
        self.send_response(200)
        self.send_header("content-type", "application/x-ndjson")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def refuse(self, message=None):
        message = message or REFUSED
        return self.reply(400, {"error": message})

    def hang_up(self):
        """Closes the connection with no answer, as a dropped one ends."""
        self.close_connection = True
        self.connection.shutdown(socket.SHUT_RDWR)

    def gateway_timeout(self):
        """The proxy in front of lila stops waiting and answers 504 in HTML;
        lila may take the request all the same."""
        data = b"<html><head><title>504 Gateway Time-out</title></head></html>\n"
        self.send_response(504)
        self.send_header("content-type", "text/html")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def fail(self, failure, what, late):
        """Answers with a MOVE_FAILS-style entry (ACTION_FAILS, CHAT_FAILS
        and the rest); late carries out a lost one."""
        if failure in ("drop", "lost"):
            print(f"{what} hung up on unanswered", flush=True)
            if failure == "lost":
                threading.Timer(LOST_AFTER, late).start()
            return self.hang_up()
        if failure == "gateway":
            print(f"{what} answered 504 by the gateway, carried out later", flush=True)
            threading.Timer(LOST_AFTER, late).start()
            return self.gateway_timeout()
        wait = getattr(failure, "retry_after", None)
        print(f"{what} answered {failure}" + (f", retry after {wait} s" if wait is not None else ""), flush=True)
        return self.reply(failure, {"error": "Too many requests" if failure == 429 else "Server error"},
                          [("retry-after", str(wait))] if wait is not None else ())

    def stream(self, path, first=None):
        """Streams PATH's lines, FIRST (or what it returns) first. The
        headers, the stream's place among those pushed to and its first
        line all go under the game's lock, so a client that acts as soon
        as the headers come (a move that ends the game, say) misses nothing:
        the stream is pushed to from before its headers."""
        game = self.game
        gone = threading.Event()
        # Set when the game ends a board stream; wakes the loop below as an
        # app hanging up does.
        ended = threading.Event()
        wake = threading.Event()

        def write(data):
            try:
                self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
                self.wfile.flush()
            except OSError:
                gone.set()
                wake.set()

        with game.lock:
            self.send_response(200)
            self.send_header("content-type", "application/x-ndjson")
            self.send_header("transfer-encoding", "chunked")
            self.end_headers()
            game.streams[path].append(write)
            if path == BOARD_STREAM:
                game.board_ends[write] = lambda: (ended.set(), wake.set())
            if callable(first):
                first = first()
            if first is not None:
                write((json.dumps(first) + "\n").encode())
            # What Opp says at ply 0, it says as the board first opens.
            greeting = game.sayings.pop(0, None) if path == BOARD_STREAM else None
            if greeting:
                game.keep_line("Opp", greeting)
                write((json.dumps(game.chat_line("Opp", greeting)) + "\n").encode())
            # Opp's mid-game lines, timed from the board's first opening.
            timed = game.sayings_during if path == BOARD_STREAM and game.status == "started" else []
            if timed:
                game.sayings_during = []
                for seconds, text in timed:
                    later = threading.Timer(seconds, game.say_during, (text, game.id))
                    later.daemon = True
                    later.start()
            if path == BOARD_STREAM and game.status != "started":
                game.end_board_stream(write)
            drop_after = game.drop_after if path == BOARD_STREAM else None
            if drop_after is not None:
                game.drop_after = None
        opened = time.monotonic()
        try:
            # Lichess keeps a quiet stream open with an empty line now and then.
            while not wake.wait(6 if drop_after is None else max(0, min(6, opened + drop_after - time.monotonic()))):
                if drop_after is not None and time.monotonic() >= opened + drop_after:
                    print(f"cutting {path}", flush=True)
                    self.close_connection = True
                    self.connection.shutdown(socket.SHUT_RDWR)
                    break
                write(b"\n")
            if ended.is_set() and not gone.is_set():
                try:
                    self.wfile.write(b"0\r\n\r\n")
                    self.wfile.flush()
                except OSError:
                    pass
                print(f"{path} ends with the game", flush=True)
        finally:
            with game.lock:
                if write in game.streams[path]:
                    game.streams[path].remove(write)
                game.board_ends.pop(write, None)

    def hold(self, first, withdrawn, settle, abandon, cut_after=None):
        """Holds a long poll open as lila holds a seek or a challenge's
        keepAliveStream: first (if any), then an empty line now and then for
        PAIR_AFTER seconds, unless withdrawn() turns true first. settle(gone)
        then gives the last lines before the end, gone saying whether it was
        withdrawn; abandon() runs instead if the app hung up, or once the
        connection is cut cut_after seconds in (if given)."""
        self.send_response(200)
        self.send_header("content-type", "application/x-ndjson")
        self.send_header("transfer-encoding", "chunked")
        self.end_headers()

        def write(data):
            self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
            self.wfile.flush()

        try:
            if first is not None:
                write((json.dumps(first) + "\n").encode())
            deadline = time.monotonic() + self.game.pair_after
            cut_at = None if cut_after is None else time.monotonic() + cut_after
            while time.monotonic() < deadline and not withdrawn():
                time.sleep(0.25)
                if cut_at is not None and time.monotonic() >= cut_at:
                    print(f"{self.path} cut", flush=True)
                    self.hang_up()
                    abandon()
                    return None
                write(b"\n")
            for line in settle(withdrawn()):
                write((json.dumps(line) + "\n").encode())
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except OSError:
            print(f"{self.path} hung up on", flush=True)
            abandon()
        return None

    def new_game(self, key, form):
        """Answers POST /api/board/seek, /api/challenge/ai or
        /api/challenge/USER; False for any other route."""
        game = self.game
        parts = key.split(" ", 1)[1].split("/")
        user = parts[3] if len(parts) == 4 and parts[1:3] == ["api", "challenge"] else None
        if key != "POST /api/board/seek" and user is None:
            return False
        with game.lock:
            started = not game.can_start()
        # The clock as posted, for the log: clock.limit in seconds for a
        # challenge, time in minutes for a seek, or days; and the position
        # asked for, if any.
        terms = (f"{form['clock.limit'][0]}+{form.get('clock.increment', ['0'])[0]}" if "clock.limit" in form
                 else f"{form['time'][0]}+{form.get('increment', ['0'])[0]}" if "time" in form
                 else f"{form['days'][0]} days" if "days" in form else "no clock")
        if "fen" in form:
            terms += f" from {form['fen'][0]}"
        if started:
            # One game at a time, and GAMES of them per run. The log still
            # shows what was asked, such as a Rematch's terms.
            print(f"{key} refused, one game at a time and GAMES per run: {terms}", flush=True)
            return not self.refuse("This stand-in plays one game at a time, GAMES per run; start it again with NO_GAME or more GAMES")
        if key == "POST /api/board/seek":
            if "days" in form:
                def post():
                    print(f"correspondence seek posted for {form['days'][0]} days", flush=True)
                if game.create_failures:
                    # A lost one is posted all the same, as on lila.
                    return not self.fail(game.create_failures.pop(0), "correspondence seek", post)
                post()
                return not self.reply(200, {"id": "Seek0001"})
            if game.create_failures:
                return not self.fail(game.create_failures.pop(0), "seek",
                                     lambda: game.start("lobby", color=asked_color(form), rated=form.get("rated") == ["true"]))
            game.seek_withdrawn.clear()
            print(f"seek posted for {form.get('time', ['?'])[0]}+{form.get('increment', ['?'])[0]}", flush=True)

            def pair(withdrawn):
                if withdrawn:
                    print("seek withdrawn", flush=True)
                else:
                    game.start("lobby", color=asked_color(form), rated=form.get("rated") == ["true"])
                return []
            return not self.hold(None, game.seek_withdrawn.is_set, pair, lambda: None)
        if user == "ai":
            level = int(form.get("level", ["1"])[0])
            print(f"computer game asked for at level {level}, {terms}", flush=True)
            if game.create_failures:
                return not self.fail(game.create_failures.pop(0), "computer game",
                                     lambda: game.start("ai", level, color=asked_color(form)))
            game.start("ai", level, color=asked_color(form))
            return not self.reply(201, {
                "id": game.id, "fullId": game.id + "abcd", "variant": game.variant(),
                "speed": game.speed, "perf": game.perf_key(), "rated": False, "fen": game.start_board().fen(), "turns": 0,
                "source": "ai", "status": {"id": 20, "name": "started"}, "createdAt": game.created_at,
                "player": game.side(game.me)})
        if user == "open":
            return not self.reply(404, {"error": "Not found"})
        failure = game.create_failures.pop(0) if game.create_failures else None
        if failure is not None and failure not in ("lost", "gateway"):
            return not self.fail(failure, "challenge", lambda: None)
        with game.lock:
            challenge = game.challenge(user, form)
            game.outgoing.append(challenge)
            game.push(EVENT_STREAM, {"type": "challenge", "challenge": challenge})
        print(f"challenge {challenge['id']} sent to {user}, {terms}", flush=True)

        def drop():
            with game.lock:
                if challenge in game.outgoing:
                    game.outgoing.remove(challenge)

        def answer(withdrawn):
            drop()
            if withdrawn:
                with game.lock:
                    game.settled[challenge["id"]] = dict(challenge, status="canceled")
                return [{"done": "canceled"}]
            print(f"{user} answers {challenge['id']}: {game.challenge_answer}", flush=True)
            if game.challenge_answer == "accept":
                with game.lock:
                    game.settled[challenge["id"]] = dict(challenge, status="accepted")
                game.start("friend", game_id=challenge["id"], color=challenge["finalColor"], rated=challenge["rated"])
                return [{"done": "accepted"}]
            with game.lock:
                game.settled[challenge["id"]] = dict(challenge, status="declined")
                game.push(EVENT_STREAM, {"type": "challengeDeclined", "challenge": dict(
                    challenge, status="declined", declineReason=DECLINE_REASONS["generic"],
                    declineReasonKey="generic")})
            return [{"done": "declined"}]
        if failure in ("lost", "gateway"):
            # Lichess holds the challenge; only its answer to the app is lost.
            threading.Timer(game.pair_after, lambda: challenge["id"] in game.withdrawn or answer(False)).start()
            if failure == "gateway":
                print("challenge answered 504 by the gateway", flush=True)
                self.gateway_timeout()
                return True
            print("challenge hung up on unanswered", flush=True)
            self.hang_up()
            return True
        answer_at = time.monotonic() + game.pair_after

        def left():
            # lila keeps a challenge whose keepAliveStream ended: only its
            # pings stop. A correspondence one stays for two weeks, and a
            # real-time one until lila's sweep of offline challengers hours
            # later, so Opp answers it at its time unless it is withdrawn.
            if challenge["id"] in game.withdrawn:
                return
            print(f"challenge {challenge['id']} left open", flush=True)
            threading.Timer(max(0.0, answer_at - time.monotonic()),
                            lambda: challenge["id"] in game.withdrawn or answer(False)).start()
        with game.lock:
            cut_after, game.challenge_cut_after = game.challenge_cut_after, None
        return not self.hold(challenge, lambda: challenge["id"] in game.withdrawn, answer, left, cut_after)

    def answer_incoming(self, challenge_id, answer, form):
        """The player's accept or decline of Opp's challenge."""
        game = self.game
        with game.lock:
            challenge = game.incoming if game.incoming and game.incoming["id"] == challenge_id else None
            refused = challenge is not None and answer == "accept" and not game.can_start()
            failure = (game.answer_failures.pop(0) if challenge is not None and not refused and game.answer_failures
                       else None)
            if challenge is not None and not refused and failure is None:
                game.settle_incoming(challenge, answer, form)
        if challenge is None:
            return self.reply(404, {"error": "Not found"})
        if refused:
            print(f"accepting {challenge_id} refused, one game at a time and GAMES per run", flush=True)
            return self.refuse("This stand-in plays one game at a time, GAMES per run; start it again with NO_GAME or more GAMES")
        if failure is not None:
            return self.fail(failure, f"{answer} of challenge {challenge_id}",
                             lambda: game.answer_late(challenge_id, answer, form))
        game.carry_answer(challenge_id, answer, form)
        return self.reply(200, {"ok": True})

    def past_game(self, key, path, body):
        """Answers a route of a game over that another has followed, as lila
        answers it for any game over; False for any other route."""
        game = self.game
        parts = path.split("/")
        with game.lock:
            ids = [part for part in parts if part in game.past]
            if not ids:
                return False
            past = game.past[ids[0]]
            if key == f"GET /api/board/game/stream/{ids[0]}":
                # As lila's for a game over: its gameFull, then the end.
                self.reply_lines([past["full"]])
            elif key == f"GET /api/board/game/{ids[0]}/chat":
                if game.chat_read_failures:
                    self.fail(game.chat_read_failures.pop(0), path, lambda: None)
                else:
                    self.reply(200, list(past["chat_log"]))
            elif key == f"GET /api/stream/game/{ids[0]}":
                self.reply_lines([past["public"]])
            elif key == f"GET /game/export/{ids[0]}":
                if game.export_failures:
                    self.fail(game.export_failures.pop(0), path, lambda: None)
                else:
                    self.reply_export(past["export"])
            elif key == f"POST /api/board/game/{ids[0]}/chat":
                # Lichess takes chat after the game, as the flood rule lets it.
                form = urllib.parse.parse_qs(body.decode())
                text = form.get("text", [""])[0]
                if form.get("room", [""])[0] == "player" and text.strip() and game.flood.allow(text):
                    past["chat_log"].append({"text": text, "user": "me"})
                    del past["chat_log"][:-CHAT_KEPT]
                self.reply(200, {"ok": True})
            elif key.startswith(f"POST /api/board/game/{ids[0]}/"):
                self.refuse("Not your turn, or game already over")
            else:
                return False
        return True

    def handle_any(self):
        game = self.game
        length = int(self.headers.get("content-length") or 0)
        body = self.rfile.read(length) if length else b""
        path = self.path.split("?")[0]
        key = f"{self.command} {path}"
        action = f"POST /api/board/game/{game.id}/"
        if key in ("POST /api/token/test", "GET /api/account"):
            time.sleep(env_float("SIGN_IN_AFTER", 0))
        if key == "POST /api/token/test":
            token = body.decode().strip()
            return self.reply(200, {token: {"userId": "me", "scopes":
                                            "board:play,challenge:read,challenge:write,preference:read"}})
        if key == "GET /api/account":
            return self.reply(200, game.account())
        if key == "DELETE /api/token":
            # Sign out: lila revokes the token and answers 204, no body.
            self.send_response(204)
            self.end_headers()
            return
        if key == "GET /api/account/playing":
            time.sleep(env_float("PLAYING_AFTER", 0))
            with game.lock:
                if game.playing_failures:
                    return self.fail(game.playing_failures.pop(0), path, lambda: None)
                return self.reply(200, game.playing())
        if key == f"GET {EVENT_STREAM}":
            # As lila's opens, with the challenges waiting for the player.
            return self.stream(EVENT_STREAM, lambda: game.incoming and {
                "type": "challenge", "challenge": game.incoming, "compat": {"bot": False, "board": True}})
        if key == f"GET /api/board/game/stream/{game.id}":
            return self.stream(BOARD_STREAM, game.game_full)
        if key == f"GET /api/tournament/{ARENA_ID}" and game.source == "arena":
            # lila's tournament JSON names berserkable only when it holds.
            return self.reply(200, {"id": ARENA_ID, "fullName": "Stand-in Arena", "nbPlayers": 2,
                                    **({"berserkable": True} if game.arena_berserkable else {})})
        if key == f"GET /api/board/game/{game.id}/chat":
            # lila's PlayApi chat read: the player room's visible lines.
            with game.lock:
                if game.chat_read_failures:
                    return self.fail(game.chat_read_failures.pop(0), path, lambda: None)
                return self.reply(200, list(game.chat_log))
        if key == f"GET /api/stream/game/{game.id}":
            return self.stream(PUBLIC_STREAM, game.public_game)
        if self.command == "GET" and path.lower() == "/api/games/user/me":
            with game.lock:
                if game.history_failures:
                    return self.fail(game.history_failures.pop(0), path, lambda: None)
                return self.reply_lines(game.history(urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)))
        if key == f"GET /game/export/{game.id}":
            with game.lock:
                if game.export_failures:
                    return self.fail(game.export_failures.pop(0), path, lambda: None)
                return self.reply_export(game.export())
        if key in ("GET /api/cloud-eval", "GET /explorer/masters", "GET /explorer/lichess"):
            query = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
            if game.lookup_failures:
                return self.fail(game.lookup_failures.pop(0), path, lambda: None)
            if path == "/api/cloud-eval":
                return self.reply(*cloud_eval(query.get("fen", [""])[0], game.cloud_up_to))
            return self.reply(*explorer(path.rsplit("/", 1)[1], query, game.explorer_empty))
        if key == "GET /api/challenge":
            with game.lock:
                return self.reply(200, {"in": [game.incoming] if game.incoming else [], "out": list(game.outgoing)})
        if key == "DELETE /api/board/seek":
            game.seek_withdrawn.set()
            return self.reply(200, {"ok": True})
        parts = path.split("/")
        if self.command == "POST" and len(parts) == 6 and parts[1:3] == ["api", "round"] and parts[4] == "add-time":
            # lila takes the game's ID or the player's full ID.
            with game.lock:
                if not parts[5].isdigit():
                    return self.refuse("Invalid seconds")
                if parts[3] in game.past:
                    return self.refuse("This game doesn't allow giving time")
                if not game.started or parts[3] not in (game.id, game.id + "abcd"):
                    return self.reply(404, {"error": "Not found"})
                refusal = game.add_time(int(parts[5]))
            return self.refuse(refusal) if refusal else self.reply(200, {"ok": True})
        if self.command == "POST" and len(parts) == 5 and parts[1:3] == ["api", "challenge"] and parts[4] == "cancel":
            with game.lock:
                waiting = any(challenge["id"] == parts[3] for challenge in game.outgoing)
                failure = game.cancel_failures.pop(0) if waiting and game.cancel_failures else None
                if failure is None and not game.cancel_sent(parts[3]):
                    return self.reply(404, {"error": "Not found"})
            if failure is not None:
                return self.fail(failure, f"cancel of challenge {parts[3]}", lambda: game.cancel_late(parts[3]))
            print(f"challenge {parts[3]} canceled", flush=True)
            return self.reply(200, {"ok": True})
        if self.command == "GET" and len(parts) == 5 and parts[1:3] == ["api", "challenge"] and parts[4] == "show":
            with game.lock:
                waiting = [challenge for challenge in game.outgoing if challenge["id"] == parts[3]]
                if game.incoming and game.incoming["id"] == parts[3]:
                    waiting.append(game.incoming)
                shown = waiting[0] if waiting else game.settled.get(parts[3])
            return self.reply(200, shown) if shown else self.reply(404, {"error": "Not found"})
        if (self.command == "POST" and len(parts) == 5 and parts[1:3] == ["api", "challenge"]
                and parts[4] in ("accept", "decline")):
            taken = game.answer_rematch(parts[3], parts[4])
            if taken is not None:
                return (self.reply(200, {"ok": True}) if taken else
                        self.refuse("This stand-in plays one game at a time, GAMES per run; start it again with more GAMES"))
            return self.answer_incoming(parts[3], parts[4], urllib.parse.parse_qs(body.decode()))
        if self.command == "POST" and self.new_game(key, urllib.parse.parse_qs(body.decode())):
            return None
        if self.past_game(key, path, body):
            return None
        if not key.startswith(action):
            return self.reply(200, ROUTES[key]) if key in ROUTES else self.reply(404, {"error": "Not found"})

        command = key[len(action):]
        if command == "chat":
            # Lichess takes chat after the game too, and echoes each line on
            # the stream, the player's own included.
            form = urllib.parse.parse_qs(body.decode())
            room, text = form.get("room", [""])[0], form.get("text", [""])[0]
            if room not in ("player", "spectator") or not text.strip():
                return self.refuse()
            if game.chat_failures:
                return self.fail(game.chat_failures.pop(0), f"chat {text!r}", lambda: game.say(text, room))
            game.say(text, room)
            return self.reply(200, {"ok": True})
        with game.lock:
            if command == "berserk":
                # lila's BotPlayer asks only Game.berserkable, finished games
                # included, and streams nothing for a berserk.
                refusal = game.berserk(game.me)
                return self.refuse(refusal) if refusal else self.reply(200, {"ok": True})
            if game.status != "started":
                return self.refuse("Not your turn, or game already over")
            if command.startswith("move/"):
                try:
                    move = chess.Move.from_uci(command[len("move/"):])
                    legal = game.board.turn == game.me and move in game.board.legal_moves
                except ValueError:
                    legal = False
                if not legal:
                    return self.refuse("Not your turn, or game already over")
                if game.move_failures:
                    return self.fail(game.move_failures.pop(0), f"move {move.uci()}", lambda: game.play_late(move))
                after = game.play(move)
            elif command in ACTIONS:
                if game.action_failures:
                    return self.fail(game.action_failures.pop(0), command, lambda: game.act_late(command))
                refusal, after = game.act(command)
                if refusal:
                    return self.refuse(refusal)
            else:
                return self.reply(404, {"error": "Not found"})
            game.push_state()
        try:
            self.reply(200, {"ok": True})
        finally:
            # Lila's opponent plays on whether or not this answer reaches the
            # player, who may have hung up on a request it timed out on.
            if after:
                after()
        return None

    do_GET = do_POST = do_DELETE = handle_any


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        # A client that hung up before its answer, as the app does on a
        # request it timed out on, is no fault here: the request was carried
        # out all the same, as lila carries it out.
        if isinstance(sys.exc_info()[1], (BrokenPipeError, ConnectionResetError)):
            print("the client hung up before its answer", flush=True)
            return
        super().handle_error(request, client_address)


def serve(port, game=None):
    """Starts the stand-in on 127.0.0.1:port; returns the server and its game."""
    game = game or Game()
    handler = type("GameHandler", (Handler,), {"game": game})
    return Server(("127.0.0.1", port), handler), game


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip().splitlines()[-1])
    server, _ = serve(int(sys.argv[1]))
    server.serve_forever()
