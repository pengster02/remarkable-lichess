import contextlib
import http.client
import importlib.util
import io
import json
from pathlib import Path
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request

try:
    import chess  # noqa: F401  (the stand-in needs python-chess)
except ImportError:
    chess = None

SCRIPT = Path(__file__).resolve().parent.parent / "standin-lichess.py"
# Long enough for a loaded machine; a passing test never waits it out.
WAIT = 15


def load_standin():
    spec = importlib.util.spec_from_file_location("standin_lichess", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@unittest.skipUnless(chess, "python-chess is not installed")
class StandinLichessTest(unittest.TestCase):
    def start(self, **environ):
        environ = {"REPLY_AFTER": "0.05", "ANSWER_AFTER": "0.05", "GONE_EVERY": "0.1", **environ}
        # The stand-in logs every request; keep it out of the test output.
        quiet = contextlib.redirect_stdout(io.StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)
        standin = load_standin()
        server, self.game = standin.serve(0, standin.Game(environ))
        self.server = server
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.base = f"http://127.0.0.1:{server.server_address[1]}"

    def request(self, method, path, body=b""):
        request = urllib.request.Request(self.base + path, data=body if method == "POST" else None, method=method)
        try:
            with urllib.request.urlopen(request, timeout=WAIT) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            return error.code, json.loads(error.read())

    def open_stream(self, path):
        response = urllib.request.urlopen(self.base + path, timeout=WAIT)
        self.addCleanup(response.close)
        return response

    def read_until(self, stream, matches):
        deadline = time.monotonic() + WAIT
        while time.monotonic() < deadline:
            line = stream.readline().strip()
            if line and matches(json.loads(line)):
                return json.loads(line)
        self.fail("the stream never sent the line")

    def played(self, count):
        return lambda line: line.get("type") == "gameState" and len(line["moves"].split()) == count

    def test_any_token_signs_in_and_the_game_is_listed(self):
        self.start()
        status, verified = self.request("POST", "/api/token/test", b"made-up")
        self.assertEqual((status, verified["made-up"]["userId"]), (200, "me"))
        self.assertEqual(self.request("GET", "/api/account")[1]["username"], "Me")
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]["gameId"], "StandIn1")
        self.assertEqual(self.request("GET", "/api/elsewhere")[0], 404)
        revoke = urllib.request.Request(self.base + "/api/token", method="DELETE")
        with urllib.request.urlopen(revoke, timeout=WAIT) as response:
            self.assertEqual((response.status, response.read()), (204, b""), "signing out, as lila answers it")

    def test_a_move_is_answered_by_a_legal_reply(self):
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 200)
        self.read_until(stream, self.played(1))
        reply = self.read_until(stream, self.played(2))["moves"].split()[1]
        board = chess.Board()
        board.push_uci("e2e4")
        self.assertIn(chess.Move.from_uci(reply), board.legal_moves)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 400, "an illegal move")

    def test_a_draw_offer_is_declined_by_the_next_move(self):
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertTrue(self.read_until(stream, lambda line: line.get("type") == "gameState").get("wdraw"))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertNotIn("wdraw", self.read_until(stream, self.played(2)))

    def test_an_accepted_takeback_goes_back_to_before_the_players_move(self):
        self.start(TAKEBACK_ANSWERS="no,yes")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.assertTrue(self.read_until(stream, lambda line: line.get("wtakeback")))
        self.read_until(stream, lambda line: line.get("type") == "gameState" and "wtakeback" not in line)
        self.assertEqual(len(self.game.moves), 2, "declined first")
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.read_until(stream, self.played(0))

    def test_a_leaving_opponent_can_be_claimed_against_on_their_turn(self):
        self.start(OPPONENT_LEAVES="2", CLAIM_IN="0")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        gone = self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.assertEqual((gone["gone"], gone["claimWinInSeconds"]), (True, 0))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 400, "on the player's turn")
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.read_until(stream, self.played(3))
        time.sleep(0.2)
        self.assertEqual(len(self.game.moves), 3, "a gone opponent makes no move")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 200)
        end = self.read_until(stream, lambda line: line.get("status") == "timeout")
        self.assertEqual(end.get("winner"), "white")
        self.assertEqual(self.request("GET", "/api/account/playing")[1]["nowPlaying"], [])

    def test_a_draw_request_claims_a_threefold_repetition(self):
        self.start(OPPONENT_MOVES="g8f6,f6g8,g8f6,f6g8")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        for ply, move in enumerate(["g1f3", "f3g1", "g1f3", "f3g1"], start=1):
            if ply == 3:
                self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/yes")[0], 200)
                self.assertTrue(self.read_until(stream, lambda line: line.get("wdraw"))["status"] == "started",
                                "twice is no repetition: an offer")
            self.request("POST", f"/api/board/game/StandIn1/move/{move}")
            self.read_until(stream, self.played(2 * ply))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/yes")[0], 200)
        ended = self.read_until(stream, lambda line: line.get("status") != "started")
        self.assertEqual((ended["status"], "winner" in ended, len(ended["moves"].split())), ("draw", False, 8))

    def test_a_draw_claim_ends_the_game_without_a_winner(self):
        self.start(OPPONENT_LEAVES="1", CLAIM_IN="0")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-draw")[0], 200)
        end = self.read_until(stream, lambda line: line.get("status") == "timeout")
        self.assertNotIn("winner", end)

    def test_no_early_draw_is_on_the_public_stream_and_refuses_draws(self):
        self.start(RULES="noEarlyDraw", OPPONENT_LEAVES="1", CLAIM_IN="0")
        public = self.open_stream("/api/stream/game/StandIn1")
        self.assertEqual(json.loads(public.readline())["rules"], ["noEarlyDraw"])
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/yes")[0], 400)
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-draw")[0], 400)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 200)

    def test_a_gone_opponent_is_claimed_against_once_the_wait_runs_out(self):
        self.start(OPPONENT_LEAVES="2", CLAIM_IN="3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        gone = self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.assertEqual((gone["gone"], gone["claimWinInSeconds"]), (True, 2),
                         "lila's whole seconds left of the wait, cut down")
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-victory")
        self.assertEqual((status, refusal["error"]), (400, "This is not the time to claim victory"),
                         "on the player's turn, as lila's BotPlayer says it")
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.read_until(stream, self.played(3))
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-victory")
        self.assertEqual((status, refusal["error"]), (400, "You cannot claim victory in this game"),
                         "before the wait runs out: lila's round reloads and the game goes on")
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-draw")
        self.assertEqual((status, refusal["error"]), (400, "You cannot claim draw in this game"))
        self.assertTrue(self.read_until(stream, lambda line: line.get("claimWinInSeconds") == 0)["gone"])
        # lila cuts the seconds left down, so 0 comes up to a second before
        # the claim can succeed (isLongGone wants the whole wait over).
        time.sleep(1.1)
        self.assertEqual(len(self.game.moves), 3, "a gone opponent makes no move")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 200)
        end = self.read_until(stream, lambda line: line.get("status") == "timeout")
        self.assertEqual(end.get("winner"), "white")

    def test_a_gone_opponent_who_comes_back_plays_on(self):
        self.start(OPPONENT_LEAVES="1", CLAIM_IN="5", OPPONENT_BACK="0.5")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertTrue(self.read_until(stream, lambda line: line.get("type") == "opponentGone")["gone"])
        back = self.read_until(stream, lambda line: line.get("type") == "opponentGone" and not line["gone"])
        self.assertEqual(back, {"type": "opponentGone", "gone": False}, "lila's setOnline: no seconds")
        self.read_until(stream, self.played(2))
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-draw")
        self.assertEqual((status, refusal["error"]), (400, "You cannot claim draw in this game"))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        after = self.read_until(stream, lambda line: line.get("type") == "opponentGone" or self.played(4)(line))
        self.assertEqual(after.get("type"), "gameState", "Opp plays on and does not leave again")

    def test_no_departure_is_told_or_claimed_where_lila_allows_no_claim(self):
        for environ, why in (({"RULES": "noClaimWin"}, "noClaimWin"), ({"CLOCK": "3d"}, "no clock")):
            with self.subTest(why):
                self.start(OPPONENT_LEAVES="2", CLAIM_IN="0", **environ)
                stream = self.open_stream("/api/board/game/stream/StandIn1")
                self.request("POST", "/api/board/game/StandIn1/move/e2e4")
                self.read_until(stream, self.played(2))
                self.request("POST", "/api/board/game/StandIn1/move/d2d4")
                self.read_until(stream, self.played(3))
                time.sleep(0.4)
                self.assertEqual(len(self.game.moves), 3, "Opp is gone all the same")
                status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-victory")
                self.assertEqual((status, refusal["error"]), (400, "This is not the time to claim victory"))
                status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-draw")
                self.assertEqual((status, refusal["error"]), (400, "You cannot claim draw in this game"))
                self.request("POST", "/api/board/game/StandIn1/resign")
                told = []
                self.read_until(stream, lambda line: told.append(line.get("type")) or line.get("status") == "resign")
                self.assertNotIn("opponentGone", told, "lila's tick tells a departure only while a claim could come")

    def test_a_gone_opponent_short_of_time_is_told_only_once_claimable(self):
        self.start(OPPONENT_LEAVES="1", CLAIM_IN="2", CLOCK="0+1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        left = time.monotonic()
        gone = self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.assertEqual((gone["gone"], gone["claimWinInSeconds"]), (True, 0),
                         "lila counts down only while the gone side's clock outlasts the wait by over 3 s")
        self.assertGreater(time.monotonic() - left, 1.5)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 200)

    def test_a_victory_claimed_without_mating_material_ends_the_game_drawn(self):
        self.start(FEN="r3k3/8/8/8/8/8/8/4K3 w - - 0 1", OPPONENT_LEAVES="1", CLAIM_IN="0")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e1e2")
        self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-victory")
        self.assertEqual((status, refusal["error"]), (400, "You cannot claim victory in this game"),
                         "lila's ResignForce ends it with no winner, and the claim fails")
        end = self.read_until(stream, lambda line: line.get("status") == "timeout")
        self.assertNotIn("winner", end)

    def test_a_seek_game_names_lilas_first_move_deadline_until_each_side_has_moved(self):
        for environ, millis in (({"SOURCE": "lobby"}, 30_000), ({"SOURCE": "pool", "CLOCK": "180+2"}, 25_000),
                                ({"SOURCE": "lobby", "CLOCK": "60+0"}, 20_000),
                                ({"SOURCE": "lobby", "VARIANT": "chess960"}, 45_000),
                                ({"SOURCE": "lobby", "CLOCK": "3d"}, None), ({}, None)):
            with self.subTest(**environ):
                self.start(**environ)
                stream = self.open_stream("/api/board/game/stream/StandIn1")
                expiration = json.loads(stream.readline())["state"].get("expiration")
                if millis is None:
                    self.assertIsNone(expiration, "a correspondence or friend game has no deadline")
                    continue
                self.assertEqual(expiration["millisToMove"], millis, "lila's timeForFirstMove")
                self.assertLess(expiration["idleMillis"], 3_000)
                self.request("POST", "/api/board/game/StandIn1/move/e2e4")
                after = self.read_until(stream, self.played(1))["expiration"]
                self.assertLess(after["idleMillis"], 1_000, "counted from the player's move")
                self.assertNotIn("expiration", self.read_until(stream, self.played(2)), "each side has moved")

    def test_a_missed_first_move_aborts_the_game_with_lilas_line(self):
        self.start(SOURCE="lobby", FIRST_MOVE="0.5")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        began = time.monotonic()
        line = self.read_until(stream, lambda line: line.get("type") == "chatLine")
        self.assertEqual((line["username"], line["text"]), ("lichess", "Game aborted by server"))
        self.assertGreaterEqual(time.monotonic() - began, 0.5 + 0.9, "a second after the deadline")
        self.assertEqual(self.read_until(stream, lambda line: line.get("type") == "gameState")["status"], "aborted")
        self.assertEqual(self.history(), [], "lila's export lists no aborted game")

    def test_opp_missing_its_first_move_loses_under_no_abort(self):
        self.start(SOURCE="lobby", FIRST_MOVE="0.5", REPLY_AFTER="3", RULES="noAbort")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        end = self.read_until(stream, lambda line: line.get("type") == "gameState" and line["status"] != "started")
        self.assertEqual((end["status"], end.get("winner"), end["moves"]), ("noStart", "white", "e2e4"),
                         "lila's Finisher.noStart: the side that did not move loses")
        self.assertEqual(self.history()[0]["status"], "noStart")

    def test_a_paired_seek_game_has_the_deadline_and_a_computer_game_none(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.1")
        events = self.open_stream("/api/stream/event")
        self.post_stream("/api/board/seek", {"rated": "false", "time": "10", "increment": "0"})
        self.read_until(events, lambda line: line.get("type") == "gameStart")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["state"]["expiration"]["millisToMove"], 30_000)
        self.start(NO_GAME="1")
        self.request("POST", "/api/challenge/ai", b"level=3&clock.limit=600&clock.increment=0")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertNotIn("expiration", json.loads(stream.readline())["state"])

    def test_a_swiss_game_starts_the_clock_at_the_first_move_deadline(self):
        self.start(SOURCE="swiss", FIRST_MOVE="0.5")
        listed = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual((listed["source"], listed["swissId"]), ("swiss", "StandSw1"))
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertIn("expiration", json.loads(stream.readline())["state"])
        time.sleep(1.8)
        self.assertEqual(self.game.status, "started", "lila starts the clock instead of aborting")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        moved = self.read_until(stream, self.played(1))
        self.assertNotIn("expiration", moved, "a running clock is no longer expirable")
        self.assertLess(moved["wtime"], self.game.start_ms, "White's clock ran from a second after the deadline")
        self.assertGreater(moved["wtime"], self.game.start_ms - 1_000)
        self.assertLess(self.read_until(stream, self.played(2))["btime"], self.game.start_ms,
                        "and Black's runs from White's move on")

    def test_a_swiss_game_keeps_lilas_tournament_rules(self):
        self.start(SOURCE="swiss", OPPONENT_LEAVES="1", CLAIM_IN="0", OPPONENT_OFFERS="1:draw")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["state"]["expiration"]["millisToMove"], 30_000,
                         "a Swiss game is no arena's (Game.isTournament): a rapid game's 30 s")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/abort"),
                         (400, {"error": "This game can no longer be aborted"}))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/yes")[0], 200)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/takeback/yes")[0], 200)
        self.assertEqual((self.game.flags["wdraw"], self.game.flags["wtakeback"]), (False, False),
                         "lila's setDraw and setTakeback ignore them, and the route answers ok")
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-victory")
        self.assertEqual((status, refusal["error"]), (400, "This is not the time to claim victory"))
        status, refusal = self.request("POST", "/api/board/game/StandIn1/claim-draw")
        self.assertEqual((status, refusal["error"]), (400, "This is not the time to claim draw"))
        status, refusal = self.request("POST", "/api/round/StandIn1/add-time/15")
        self.assertEqual((status, refusal["error"]), (400, "This game doesn't allow giving time"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/resign")[0], 200)
        end = self.read_until(stream, lambda line: line.get("type") == "opponentGone"
                              or line.get("type") == "gameState" and line["status"] != "started")
        self.assertEqual((end.get("status"), end.get("winner"), "bdraw" in end), ("resign", "black", False),
                         "no departure notice, no draw offer from Opp before ply 60, and resigning loses")
        self.start(RULES="noAbort")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/abort"),
                         (400, {"error": "This game can no longer be aborted"}))

    def test_an_arena_game_names_its_tournament_and_loses_a_missed_first_move(self):
        self.start(SOURCE="arena")
        listed = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual((listed["source"], listed["tournamentId"]), ("arena", "StandAr1"))
        full = json.loads(self.open_stream("/api/board/game/stream/StandIn1").readline())
        self.assertEqual(full["tournamentId"], "StandAr1")
        self.assertEqual(full["state"]["expiration"]["millisToMove"], 25_000,
                         "an arena's game is Game.isTournament: a rapid game's 25 s")
        self.assertEqual(self.request("GET", "/api/tournament/StandAr1")[1]["berserkable"], True)
        self.start(SOURCE="arena", ARENA_NO_BERSERK="1")
        self.assertNotIn("berserkable", self.request("GET", "/api/tournament/StandAr1")[1])
        self.start(SOURCE="arena", FIRST_MOVE="0.5")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        end = self.read_until(stream, lambda line: line.get("type") == "chatLine"
                              or line.get("type") == "gameState" and line["status"] != "started")
        self.assertEqual((end.get("status"), end.get("winner")), ("noStart", "black"),
                         "Finisher.noStart: the side that did not move loses, with no aborted line")
        self.assertEqual(self.history()[0]["status"], "noStart")

    def test_an_arena_game_keeps_lilas_tournament_rules(self):
        self.start(SOURCE="arena", OPPONENT_LEAVES="1", CLAIM_IN="0", OPPONENT_REMATCH="0.1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        events = self.open_stream("/api/stream/event")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/abort"),
                         (400, {"error": "This game can no longer be aborted"}))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/takeback/yes")[0], 200)
        self.assertFalse(self.game.flags["wtakeback"], "lila's setTakeback asks nothing in a tournament's game")
        status, refusal = self.request("POST", "/api/round/StandIn1/add-time/15")
        self.assertEqual((status, refusal["error"]), (400, "This game doesn't allow giving time"))
        self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        time.sleep(1.1)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/claim-victory")[0], 200,
                         "an arena's game may be claimed, unlike a Swiss one")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertEqual((finish["status"]["name"], finish["winner"]), ("timeout", "white"))
        time.sleep(0.5)
        self.assertIsNone(self.game.rematch_offer, "Rematcher.couldRematch: no rematch in a tournament")

    def test_a_berserk_takes_lilas_penalty_and_increment_and_streams_nothing(self):
        self.start(SOURCE="arena", CLOCK="180+2")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        start_ms = json.loads(stream.readline())["state"]["wtime"]
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/berserk"), (200, {"ok": True}))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        moved = self.read_until(stream, lambda line: line.get("type") == "gameState")
        self.assertEqual((len(moved["moves"].split()), moved["wtime"]), (1, start_ms - 90_000),
                         "nothing streamed for the berserk; half of 180 s off at the next move")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/berserk"), (200, {"ok": True}),
                         "lila answers by Game.berserkable alone, and takes the penalty once")
        replied = self.read_until(stream, self.played(2))
        self.assertEqual(replied["wtime"], start_ms - 90_000)
        status, refusal = self.request("POST", "/api/board/game/StandIn1/berserk")
        self.assertEqual((status, refusal["error"]), (400, "Cannot berserk"), "each side has moved")
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.assertLess(self.read_until(stream, self.played(3))["wtime"], start_ms - 90_000,
                        "a berserk side gets no increment")
        self.assertGreater(self.read_until(stream, self.played(4))["btime"], start_ms, "Opp gets its 2 s")
        for clock, penalty in (("60+2", 0), ("600+0", 300_000)):
            with self.subTest(clock):
                self.start(SOURCE="arena", CLOCK=clock)
                self.request("POST", "/api/board/game/StandIn1/berserk")
                self.assertEqual(self.game.time_left(chess.WHITE), self.game.start_ms - penalty,
                                 "no penalty under 40 times the increment")
        for env in ({"SOURCE": "arena", "CLOCK": "0+3"}, {"SOURCE": "lobby"}, {}):
            with self.subTest(env):
                self.start(**env)
                status, refusal = self.request("POST", "/api/board/game/StandIn1/berserk")
                self.assertEqual((status, refusal["error"]), (400, "Cannot berserk"))

    def test_opp_berserks_before_its_first_move(self):
        self.start(SOURCE="arena", PLAYER_COLOR="black", OPPONENT_BERSERKS="1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        start_ms = json.loads(stream.readline())["state"]["btime"]
        moved = self.read_until(stream, self.played(1))
        self.assertEqual((moved["wtime"], moved["btime"]), (start_ms - 300_000, start_ms))

    def test_an_arena_or_swiss_pairs_its_next_game_after_one_ends(self):
        for source, event in (("arena", ("tournamentId", "StandAr1")), ("swiss", ("swissId", "StandSw1"))):
            with self.subTest(source):
                self.start(SOURCE=source, GAMES="2", NEXT_PAIRING="0.3", OPPONENT_RESIGNS="1")
                events = self.open_stream("/api/stream/event")
                self.request("POST", "/api/board/game/StandIn1/move/e2e4")
                self.read_until(events, lambda line: line.get("type") == "gameFinish")
                paired = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
                self.assertEqual((paired["id"], paired["source"], paired[event[0]], paired["color"]),
                                 ("StandIn2", source, event[1], "black"))
                full = json.loads(self.open_stream("/api/board/game/stream/StandIn2").readline())
                self.assertIn("expiration", full["state"], "the paired game has its own first-move deadline")
                self.assertEqual(self.request("POST", "/api/board/game/StandIn2/abort"),
                                 (400, {"error": "This game can no longer be aborted"}))
        self.start(SOURCE="arena", NEXT_PAIRING="0.1", OPPONENT_RESIGNS="1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        time.sleep(0.5)
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"], [],
                         "no game left to play, so none is paired")
        self.start(SOURCE="lobby", GAMES="2", NEXT_PAIRING="0.1", OPPONENT_RESIGNS="1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        time.sleep(0.5)
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"], [],
                         "a seek pairs no next game")

    def test_the_game_is_exported_for_review_in_san(self):
        self.start(OPPONENT_LEAVES="1", CLAIM_IN="0")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/g1f3")
        self.read_until(stream, lambda line: line.get("type") == "opponentGone")
        self.request("POST", "/api/board/game/StandIn1/claim-victory")
        status, export = self.request("GET", "/game/export/StandIn1?clocks=true")
        self.assertEqual(status, 200)
        self.assertEqual((export["id"], export["moves"], export["status"], export["winner"]),
                         ("StandIn1", "Nf3", "timeout", "white"))
        self.assertEqual(export["players"]["white"]["user"]["id"], "me")

    def test_aborting_ends_the_game_only_before_each_side_has_moved(self):
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/abort")[0], 400)
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/abort")[0], 200)
        self.read_until(stream, lambda line: line.get("status") == "aborted")

    def test_resigning_ends_the_game(self):
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/resign")[0], 200)
        end = self.read_until(stream, lambda line: line.get("status") == "resign")
        self.assertEqual(end.get("winner"), "black")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 400)

    def test_the_opponents_draw_offer_is_declined_or_accepted(self):
        self.start(OPPONENT_OFFERS="2:draw,4:draw")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertTrue(self.read_until(stream, self.played(2)).get("bdraw"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/no")[0], 200)
        self.assertNotIn("bdraw", self.read_until(stream, lambda line: line.get("type") == "gameState"))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.assertTrue(self.read_until(stream, self.played(4)).get("bdraw"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/draw/yes")[0], 200)
        end = self.read_until(stream, lambda line: line.get("status") == "draw")
        self.assertNotIn("winner", end)
        self.assertTrue(end.get("bdraw"), "the accepted offer stays on the final frame, as on lila")

    def test_a_move_declines_the_opponents_offer(self):
        self.start(OPPONENT_OFFERS="2:takeback")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertTrue(self.read_until(stream, self.played(2)).get("btakeback"))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.assertNotIn("btakeback", self.read_until(stream, self.played(3)))

    def test_the_opponents_takeback_goes_back_over_its_move_and_it_plays_again(self):
        self.start(OPPONENT_OFFERS="2:takeback")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertTrue(self.read_until(stream, self.played(2)).get("btakeback"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/takeback/yes")[0], 200)
        back = self.read_until(stream, self.played(1))
        self.assertNotIn("btakeback", back)
        again = self.read_until(stream, self.played(2))
        self.assertNotIn("btakeback", again, "offered once")
        # Our own proposal still goes to Opp as before.
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.assertTrue(self.read_until(stream, lambda line: line.get("wtakeback")))

    def test_the_player_withdraws_its_own_offers_as_on_lila(self):
        self.start(TAKEBACK_ANSWERS="yes", ANSWER_AFTER="0.3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertTrue(self.read_until(stream, lambda line: line.get("wdraw")))
        self.request("POST", "/api/board/game/StandIn1/draw/no")
        self.read_until(stream, lambda line: line.get("type") == "gameState" and "wdraw" not in line)
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.assertTrue(self.read_until(stream, lambda line: line.get("wtakeback")))
        self.request("POST", "/api/board/game/StandIn1/takeback/no")
        self.read_until(stream, lambda line: line.get("type") == "gameState" and "wtakeback" not in line)
        time.sleep(0.6)
        self.assertEqual(len(self.game.moves), 2, "a withdrawn proposal is not answered")

    def test_refused_moves_are_not_played(self):
        self.start(MOVE_FAILS="429,500")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 429)
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 500)
        self.assertEqual(self.game.moves, [])
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 200)
        self.read_until(stream, self.played(2))

    def test_a_dropped_move_is_not_played_and_a_lost_one_is(self):
        self.start(MOVE_FAILS="drop,lost")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        hung_up = (urllib.error.URLError, ConnectionError, http.client.HTTPException)
        with self.assertRaises(hung_up):
            self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.game.moves, [], "a dropped move is not played")
        with self.assertRaises(hung_up):
            self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.game.moves, [], "a lost move is played only after the hang-up")
        self.read_until(stream, self.played(2))
        self.assertEqual(self.game.moves[0], "e2e4", "a lost move is played, though unanswered")

    def test_the_opponent_plays_on_when_a_moves_answer_cannot_be_sent(self):
        # Lichess gone quiet (Wi-Fi lost, say) can read a move only after the
        # app has given up on it and hung up. Lila plays it then, and the
        # opponent answers it, whatever became of the move's own answer.
        self.start()
        handler = self.server.RequestHandlerClass
        reply = handler.reply

        def hung_up_on(request, status, body):
            if "/move/" in request.path:
                raise BrokenPipeError(32, "Broken pipe")
            return reply(request, status, body)

        handler.reply = hung_up_on
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        with contextlib.redirect_stderr(io.StringIO()) as errors:
            with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
                self.request("POST", "/api/board/game/StandIn1/move/e2e4")
            self.read_until(stream, self.played(2))
        self.assertEqual(self.game.moves[0], "e2e4")
        self.assertNotIn("Traceback", errors.getvalue(), "a client that hung up is no fault of the stand-in's")

    def test_a_gateway_timeout_answers_504_and_plays_the_move_later(self):
        self.start(MOVE_FAILS="gateway", ACTION_FAILS="gateway")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        request = urllib.request.Request(self.base + "/api/board/game/StandIn1/move/e2e4", data=b"", method="POST")
        with self.assertRaises(urllib.error.HTTPError) as answered:
            urllib.request.urlopen(request, timeout=WAIT)
        self.assertEqual(answered.exception.code, 504)
        self.assertIn(b"504 Gateway Time-out", answered.exception.read(), "the proxy's HTML, not lila's JSON")
        self.assertEqual(self.game.moves, [], "played only after the 504")
        self.read_until(stream, self.played(2))
        self.assertEqual(self.game.moves[0], "e2e4", "lila took the move the gateway gave up on")
        request = urllib.request.Request(self.base + "/api/board/game/StandIn1/resign", data=b"", method="POST")
        with self.assertRaises(urllib.error.HTTPError) as answered:
            urllib.request.urlopen(request, timeout=WAIT)
        self.assertEqual(answered.exception.code, 504)
        self.assertEqual(self.read_until(stream, lambda line: line.get("status") != "started")["status"], "resign")

        self.start(NO_GAME="1", CREATE_FAILS="gateway", PAIR_AFTER="0.1")
        events = self.open_stream("/api/stream/event")
        request = urllib.request.Request(self.base + "/api/challenge/Opp", data=b"clock.limit=300&clock.increment=0",
                                         method="POST")
        with self.assertRaises(urllib.error.HTTPError) as answered:
            urllib.request.urlopen(request, timeout=WAIT)
        self.assertEqual(answered.exception.code, 504)
        self.read_until(events, lambda line: line.get("type") == "gameStart")

    def test_game_actions_fail_as_moves_do(self):
        self.start(ACTION_FAILS="429,lost")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/resign")[0], 429)
        self.assertEqual(self.game.status, "started", "a refused resignation is not carried out")
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertFalse(self.game.flags["wdraw"], "a lost action is carried out only after the hang-up")
        self.assertTrue(self.read_until(stream, lambda line: line.get("wdraw")))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/resign")[0], 200, "the faults are spent")

    def test_chat_is_echoed_and_the_opponent_speaks_as_told(self):
        self.start(OPPONENT_SAYS="0:Hi there;2:Good luck, have fun")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        chat = lambda line: line.get("type") == "chatLine"
        self.assertEqual(self.read_until(stream, chat),
                         {"type": "chatLine", "room": "player", "username": "Opp", "text": "Hi there"})
        body = urllib.parse.urlencode({"room": "player", "text": "Hello"}).encode()
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", body)[0], 200)
        self.assertEqual(self.read_until(stream, chat)["text"], "Hello", "lila echoes the player's own line")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.read_until(stream, chat)["text"], "Good luck, have fun")
        self.request("POST", "/api/board/game/StandIn1/resign")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", body)[0], 200, "after the game too")
        self.assertEqual(stream.read().strip(), b"", "lila's stream ended with the game: no echo")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", b"room=player&text=")[0], 400)

    def test_the_opponent_types_a_line_between_moves(self):
        self.start(OPPONENT_SAYS_DURING="0.2:Good luck;1.5:Too late")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        self.assertEqual(self.read_until(stream, lambda line: line.get("type") == "chatLine"),
                         {"type": "chatLine", "room": "player", "username": "Opp", "text": "Good luck"})
        self.assertEqual(self.game.moves, [], "typed on the player's turn, with no move")
        self.request("POST", "/api/board/game/StandIn1/resign")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        time.sleep(1.8)
        self.assertNotIn("Too late", [line["text"] for line in self.game.chat_log],
                         "a line due once the game is over is never said")

    def test_the_board_stream_ends_with_the_games_final_state(self):
        # As lila's GameStateStream: Opp's "gg" before it resigns arrives,
        # then the final state, then the stream ends; the player's chat is
        # still taken after the end, but nothing reaches a stream.
        self.start(OPPONENT_SAYS="3:gg", OPPONENT_RESIGNS="3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        said = self.read_until(stream, lambda line: line.get("type") == "chatLine")
        self.assertEqual(said, {"type": "chatLine", "room": "player", "username": "Opp", "text": "gg"})
        ended = json.loads(stream.readline())
        self.assertEqual((ended["status"], ended["winner"]), ("resign", "white"))
        self.assertEqual(stream.read().strip(), b"", "the stream ends with the game")
        body = urllib.parse.urlencode({"room": "player", "text": "Good game"}).encode()
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", body)[0], 200)

        # Opened on the finished game: its gameFull, which holds the result, then the end.
        again = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(again.readline())
        self.assertEqual((full["type"], full["state"]["status"]), ("gameFull", "resign"))
        self.assertEqual(again.read().strip(), b"")

    def test_a_line_at_the_ply_opps_move_ends_the_game_arrives_before_it(self):
        # Opp mates with its second move and says "gg" at that ply: the line
        # comes just before the final state, as the stream ends with it.
        self.start(OPPONENT_MOVES="e7e5,d8h4", OPPONENT_SAYS="4:gg")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        self.request("POST", "/api/board/game/StandIn1/move/f2f3")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/g2g4")
        said = self.read_until(stream, lambda line: line.get("type") == "chatLine")
        self.assertEqual(said, {"type": "chatLine", "room": "player", "username": "Opp", "text": "gg"})
        ended = json.loads(stream.readline())
        self.assertEqual((ended["status"], ended["winner"], len(ended["moves"].split())), ("mate", "black", 4))
        self.assertEqual(stream.read().strip(), b"", "the stream ends with the game")

    def test_the_chat_read_finds_the_player_room_and_lines_typed_after_the_end(self):
        # As lila's PlayApi chat read: the player room's lines, oldest first,
        # each with its author's user ID; what Opp types after the end
        # reaches only this read, as the stream has ended.
        self.start(OPPONENT_SAYS="2:Good luck", OPPONENT_RESIGNS="3", OPPONENT_SAYS_AFTER="0.3:gg;0.6:Thanks")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        say = lambda room, text: self.request("POST", "/api/board/game/StandIn1/chat",
                                              urllib.parse.urlencode({"room": room, "text": text}).encode())
        say("player", "Hello")
        say("spectator", "Hi all")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("text") == "Good luck")
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        self.assertEqual(self.request("GET", "/api/board/game/StandIn1/chat"),
                         (200, [{"text": "Hello", "user": "me"}, {"text": "Good luck", "user": "opp"}]),
                         "the spectator room is not the player room")
        say("player", "Good game")
        deadline = time.monotonic() + WAIT
        while time.monotonic() < deadline and len(self.request("GET", "/api/board/game/StandIn1/chat")[1]) < 5:
            time.sleep(0.05)
        self.assertEqual([(line["user"], line["text"]) for line in self.request("GET", "/api/board/game/StandIn1/chat")[1]],
                         [("me", "Hello"), ("opp", "Good luck"), ("me", "Good game"), ("opp", "gg"), ("opp", "Thanks")])
        self.assertEqual(stream.read().strip(), b"", "nothing after the end reached the stream")

        # lila keeps the latest 150 lines.
        game = self.game
        with game.lock:
            for number in range(200):
                game.keep_line("Opp", f"line {number}")
        lines = self.request("GET", "/api/board/game/StandIn1/chat")[1]
        self.assertEqual((len(lines), lines[0]["text"], lines[-1]["text"]), (150, "line 50", "line 199"))

    def test_lilas_system_lines_are_in_the_player_room(self):
        # Messenger.system's persistent lines, from the "lichess" account, on
        # the stream and in the chat read; a takeback offer's is volatile.
        self.start(OPPONENT_OFFERS="2:draw,4:draw", TAKEBACK_ANSWERS="yes")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        system = lambda line: line.get("type") == "chatLine" and line["username"] == "lichess"
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.assertEqual(self.read_until(stream, system)["text"], "Black offers draw")
        self.request("POST", "/api/board/game/StandIn1/draw/no")
        self.assertEqual(self.read_until(stream, system)["text"], "White declines draw")
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertEqual(self.read_until(stream, system)["text"], "White offers draw", "said once")
        self.request("POST", "/api/board/game/StandIn1/draw/no")
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.assertEqual(self.read_until(stream, system)["text"], "Black accepts takeback")
        # Back to the start; Opp's next offer comes with ply 4.
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/g1f3")
        self.assertEqual(self.read_until(stream, system)["text"], "Black offers draw")
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertEqual(self.read_until(stream, system)["text"], "Draw offer accepted")
        self.assertEqual(self.read_until(stream, lambda line: line.get("status") is not None)["status"], "draw")
        self.assertEqual([line["text"] for line in self.request("GET", "/api/board/game/StandIn1/chat")[1]],
                         ["Black offers draw", "White declines draw", "White offers draw",
                          "Black accepts takeback", "Black offers draw", "Draw offer accepted"])

    def test_chat_lines_fail_as_moves_do(self):
        self.start(CHAT_FAILS="429,drop,lost")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        say = lambda text: self.request("POST", "/api/board/game/StandIn1/chat",
                                        urllib.parse.urlencode({"room": "player", "text": text}).encode())
        self.assertEqual(say("Hello")[0], 429)
        for text in ("Good luck", "Have fun!"):
            with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
                say(text)
        chat = lambda line: line.get("type") == "chatLine"
        self.assertEqual(self.read_until(stream, chat)["text"], "Have fun!",
                         "only the lost line is echoed, after the hang-up")
        self.assertEqual(say("You too!")[0], 200, "the faults are spent")
        self.assertEqual(self.read_until(stream, chat)["text"], "You too!")

    def test_chat_reads_fail_as_told_the_games_and_one_overs(self):
        # CHAT_READ_FAILS answers the first chat reads, whichever game they
        # read; a lost read carries nothing out.
        self.start(CHAT_READ_FAILS="429,drop,503:5", GAMES="2", OPPONENT_RESIGNS="1", PAIR_AFTER="0.1")
        read = lambda game_id: self.request("GET", f"/api/board/game/{game_id}/chat")

        def retry_after(game_id):
            # The wait a fault's answer names, if it names one.
            try:
                urllib.request.urlopen(f"{self.base}/api/board/game/{game_id}/chat", timeout=WAIT).close()
            except urllib.error.HTTPError as error:
                return error.code, error.headers.get("retry-after")
            return 200, None
        self.assertEqual(retry_after("StandIn1"), (429, None), "lila's 429 names no wait")
        self.start(CHAT_READ_FAILS="429,drop,503:5", GAMES="2", OPPONENT_RESIGNS="1", PAIR_AFTER="0.1")
        self.assertEqual(read("StandIn1"), (429, {"error": "Too many requests"}))
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            read("StandIn1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        sent = self.post_stream("/api/challenge/Opp", {"rated": "false", "keepAliveStream": "true"})
        next_id = json.loads(sent.readline())["id"]
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        self.assertEqual(retry_after("StandIn1"), (503, "5"), "the game over's read takes the next fault, "
                         "with the wait it names")
        self.assertEqual(read("StandIn1"), (200, []), "the faults are spent")
        self.assertEqual(read(next_id), (200, []))

    def test_a_line_lilas_flood_rule_drops_is_answered_and_never_echoed(self):
        # lila's security.Flood: a line near either of the last two taken is
        # dropped, presets aside, and so is a sixth within 10 s of the fifth
        # before it. lila answers the POST all the same and publishes none.
        self.start(OPPONENT_SAYS="2:ok")
        now = [100.0]
        self.game.flood.clock = lambda: now[0]
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        say = lambda text: self.request("POST", "/api/board/game/StandIn1/chat",
                                        urllib.parse.urlencode({"room": "player", "text": text}).encode())[0]
        chat = lambda line: line.get("type") == "chatLine"
        for text in ("nice move", "Good game", "Good game", "what a game", "what a game!", "four", "five"):
            self.assertEqual(say(text), 200, text)
            now[0] += 1
        # Opp's line follows the player's move on the stream: what was taken
        # came before it, and nothing else did.
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        heard = []
        while not heard or heard[-1] != ("Opp", "ok"):
            line = self.read_until(stream, chat)
            heard.append((line["username"], line["text"]))
        self.assertEqual(heard, [("Me", "nice move"), ("Me", "Good game"), ("Me", "Good game"),
                                 ("Me", "what a game"), ("Me", "four"), ("Opp", "ok")])

        # Ten seconds after the fifth line before it, a line is taken again;
        # a minute's quiet forgets every line taken, near ones too.
        now[0] = 110.0
        self.assertEqual(say("five"), 200)
        self.assertEqual(self.read_until(stream, chat)["text"], "five")
        self.assertEqual(say("five!"), 200)
        now[0] = 170.0
        self.assertEqual(say("five!"), 200)
        self.assertEqual(self.read_until(stream, chat)["text"], "five!")

    def post_stream(self, path, fields):
        request = urllib.request.Request(self.base + path, data=urllib.parse.urlencode(fields).encode(),
                                         method="POST")
        response = urllib.request.urlopen(request, timeout=WAIT)
        self.addCleanup(response.close)
        return response

    def lines(self, response):
        return [json.loads(line) for line in response.read().splitlines() if line.strip()]

    def test_with_no_game_a_seek_is_paired_after_a_while(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.3")
        events = self.open_stream("/api/stream/event")
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1], {"nowPlaying": []})
        started = time.monotonic()
        seek = self.post_stream("/api/board/seek", {"rated": "false", "time": "10", "increment": "0"})
        self.assertEqual(self.lines(seek), [], "the seek streams nothing and ends once paired")
        self.assertGreaterEqual(time.monotonic() - started, 0.3)
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["source"], start["compat"]["board"]), ("StandIn1", "lobby", True))
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]["source"], "lobby")
        status, refused = self.request("POST", "/api/challenge/ai", b"level=1")
        self.assertEqual(status, 400, "one game per run")
        self.assertIn("NO_GAME", refused["error"])
        self.assertEqual(self.request("POST", "/api/board/seek", b"rated=false&days=3")[0], 400)

    def test_a_withdrawn_seek_is_never_paired(self):
        self.start(NO_GAME="1", PAIR_AFTER="1")
        seek = self.post_stream("/api/board/seek", {"rated": "false", "time": "10", "increment": "0"})
        self.assertEqual(self.request("DELETE", "/api/board/seek")[0], 200)
        self.assertEqual(self.lines(seek), [])
        time.sleep(1.2)
        self.assertFalse(self.game.started)
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1], {"nowPlaying": []})
        self.assertEqual(self.request("POST", "/api/board/seek", b"rated=false&days=3"), (200, {"id": "Seek0001"}),
                         "a correspondence seek answers its id")
        self.assertFalse(self.game.started, "and is never joined")

    def test_a_computer_game_starts_at_once(self):
        self.start(NO_GAME="1")
        events = self.open_stream("/api/stream/event")
        status, created = self.request("POST", "/api/challenge/ai", b"level=3&clock.limit=600&clock.increment=0")
        self.assertEqual((status, created["id"], created["source"]), (201, "StandIn1", "ai"))
        self.assertEqual(self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]["opponent"],
                         {"id": None, "username": "A.I. level 3", "ai": 3})
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["black"], {"aiLevel": 3})
        self.assertEqual(self.request("GET", "/game/export/StandIn1")[1]["players"]["black"], {"aiLevel": 3})
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/takeback/yes")[0], 200)
        self.assertEqual(self.game.moves, [], "the computer is asked nothing: back at once")
        self.read_until(stream, self.played(0))

    def test_a_challenge_is_listed_then_accepted(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.3")
        events = self.open_stream("/api/stream/event")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual((challenge["status"], challenge["destUser"]["name"]), ("created", "Friend"))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [challenge])
        self.assertEqual(self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]["id"],
                         challenge["id"])
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["source"]), (challenge["id"], "friend"),
                         "lila gives the game the challenge's ID")
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [])
        stream = self.open_stream(f"/api/board/game/stream/{challenge['id']}")
        self.assertEqual(json.loads(stream.readline())["id"], challenge["id"])
        self.request("POST", f"/api/board/game/{challenge['id']}/move/e2e4")
        self.read_until(stream, self.played(2))

    def test_a_challenge_is_listed_with_the_terms_asked(self):
        self.start(NO_GAME="1", PAIR_AFTER="5")
        clock = json.loads(self.post_stream("/api/challenge/Friend", {
            "rated": "false", "clock.limit": "90", "clock.increment": "3", "keepAliveStream": "true"}).readline())
        self.assertEqual(clock["timeControl"], {"type": "clock", "limit": 90, "increment": 3, "show": "1.5+3"})
        self.assertEqual((clock["speed"], clock["perf"]["name"]), ("blitz", "Blitz"))
        days = json.loads(self.post_stream("/api/challenge/Pal", {
            "rated": "false", "days": "3", "keepAliveStream": "true"}).readline())
        self.assertEqual((days["timeControl"], days["speed"]),
                         ({"type": "correspondence", "daysPerTurn": 3}, "correspondence"))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [clock, days])

    def test_a_challenge_is_declined_or_withdrawn(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.3", CHALLENGE_ANSWER="decline")
        events = self.open_stream("/api/stream/event")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        json.loads(sent.readline())
        self.assertEqual(self.lines(sent), [{"done": "declined"}])
        declined = self.read_until(events, lambda line: line.get("type") == "challengeDeclined")["challenge"]
        self.assertEqual(declined["status"], "declined")
        self.assertFalse(self.game.started)

        self.game.pair_after = 5
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertNotEqual(challenge["id"], declined["id"])
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/cancel")[0], 200)
        self.assertEqual(self.lines(sent), [{"done": "canceled"}])
        self.assertEqual(self.read_until(events, lambda line: line.get("type") == "challengeCanceled")["challenge"]["id"],
                         challenge["id"])
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [])
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/cancel")[0], 404)
        self.assertFalse(self.game.started)

    def test_new_game_requests_fail_as_moves_do(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.3", CREATE_FAILS="429,drop,lost")
        events = self.open_stream("/api/stream/event")
        self.assertEqual(self.request("POST", "/api/board/seek", b"rated=false&time=10&increment=0")[0], 429)
        hung_up = (urllib.error.URLError, ConnectionError, http.client.HTTPException)
        with self.assertRaises(hung_up):
            self.request("POST", "/api/challenge/Friend", b"rated=false&keepAliveStream=true")
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [], "a dropped challenge was never made")
        with self.assertRaises(hung_up):
            self.request("POST", "/api/challenge/ai", b"level=2")
        self.assertFalse(self.game.started, "a lost computer game starts only after the hang-up")
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["source"], start["opponent"]["ai"]), ("ai", 2))

    def test_a_correspondence_seek_fails_as_the_others_do(self):
        self.start(NO_GAME="1", CREATE_FAILS="500,lost")
        seek = b"rated=false&days=3&color=random"
        self.assertEqual(self.request("POST", "/api/board/seek", seek)[0], 500)
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", "/api/board/seek", seek)
        self.assertEqual(self.request("POST", "/api/board/seek", seek), (200, {"id": "Seek0001"}))

    def test_a_lost_challenge_is_still_answered(self):
        self.start(NO_GAME="1", PAIR_AFTER="0.3", CREATE_FAILS="lost")
        events = self.open_stream("/api/stream/event")
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", "/api/challenge/Friend", b"rated=false&keepAliveStream=true")
        sent = self.request("GET", "/api/challenge")[1]["out"]
        self.assertEqual(len(sent), 1, "Lichess holds it")
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], sent[0]["id"])

    def test_a_challenge_hung_up_on_stays_and_is_answered(self):
        # lila keeps a challenge whose keepAliveStream ended, as only its
        # pings stop: still listed, answered at its time, and withdrawn only
        # by a cancel.
        self.start(NO_GAME="1", PAIR_AFTER="2")
        events = self.open_stream("/api/stream/event")
        sent = self.post_stream("/api/challenge/Pal", {"rated": "false", "days": "3", "keepAliveStream": "true"})
        days = json.loads(sent.readline())
        sent.close()
        time.sleep(1)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [days], "Lichess still holds it")
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], days["id"])

    def test_a_challenge_hung_up_on_then_withdrawn_is_not_answered(self):
        self.start(NO_GAME="1", PAIR_AFTER="1.5")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        clock = json.loads(sent.readline())
        sent.close()
        time.sleep(0.75)
        self.assertEqual(self.request("POST", f"/api/challenge/{clock['id']}/cancel")[0], 200)
        time.sleep(1.5)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [])
        self.assertFalse(self.game.started, "a withdrawn challenge is never answered")

    def test_a_challenges_status_is_shown_as_lila_shows_it(self):
        # The app reads a sent challenge's status before withdrawing it
        # (a cancel would abort the game of one just accepted), so an open
        # one must show "created", or the withdrawal is never sent.
        self.start(NO_GAME="1", PAIR_AFTER="5")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show"), (200, challenge))
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/cancel")[0], 200)
        shown = self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]
        self.assertEqual((shown["id"], shown["status"]), (challenge["id"], "canceled"))
        self.assertEqual(self.request("GET", "/api/challenge/Nothing1/show")[0], 404)

        self.game.pair_after = 0.3
        for answer, status in (("decline", "declined"), ("accept", "accepted")):
            self.game.challenge_answer = answer
            sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
            challenge = json.loads(sent.readline())
            self.assertEqual(self.lines(sent), [{"done": status}])
            self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], status)

        self.start(NO_GAME="1", INCOMING="stay")
        challenge = self.request("GET", "/api/challenge")[1]["in"][0]
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show"), (200, challenge))
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept")[0], 200)
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "accepted")

    def test_a_challenge_cut_off_stays_and_is_answered_unless_withdrawn(self):
        # A dropped connection ends the wait without a done line; lila keeps
        # the challenge, as for any it was hung up on. Only the first is cut.
        self.start(NO_GAME="1", PAIR_AFTER="1.5", CHALLENGE_CUT_AFTER="0.5")
        events = self.open_stream("/api/stream/event")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        with self.assertRaises((ConnectionError, http.client.HTTPException, ValueError, OSError)):
            self.lines(sent)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [challenge], "Lichess still holds it")
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "created")
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], challenge["id"])

        self.start(NO_GAME="1", PAIR_AFTER="1.5", CHALLENGE_CUT_AFTER="0.5")
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        with self.assertRaises((ConnectionError, http.client.HTTPException, ValueError, OSError)):
            self.lines(sent)
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/cancel")[0], 200)
        time.sleep(1.5)
        self.assertFalse(self.game.started, "a withdrawn challenge is never answered")
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "canceled")
        self.game.pair_after = 0.3
        sent = self.post_stream("/api/challenge/Friend", {"rated": "false", "keepAliveStream": "true"})
        json.loads(sent.readline())
        self.assertEqual(self.lines(sent), [{"done": "accepted"}], "only the first challenge is cut")

    def test_a_sent_challenges_cancel_fails_as_actions_do(self):
        self.start(NO_GAME="1", PAIR_AFTER="30", CANCEL_FAILS="429,lost")
        events = self.open_stream("/api/stream/event")
        sent = self.post_stream("/api/challenge/Pal", {"rated": "false", "days": "3", "keepAliveStream": "true"})
        days = json.loads(sent.readline())
        sent.close()
        self.assertEqual(self.request("POST", f"/api/challenge/{days['id']}/cancel")[0], 429)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [days], "a refused cancel leaves it")
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", f"/api/challenge/{days['id']}/cancel")
        canceled = self.read_until(events, lambda line: line.get("type") == "challengeCanceled")["challenge"]
        self.assertEqual(canceled["id"], days["id"], "a lost cancel withdraws it all the same")
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [])
        self.assertEqual(self.request("GET", f"/api/challenge/{days['id']}/show")[1]["status"], "canceled")
        self.assertEqual(self.request("POST", f"/api/challenge/{days['id']}/cancel")[0], 404)

        self.start(NO_GAME="1", PAIR_AFTER="30", CANCEL_FAILS="gateway")
        sent = self.post_stream("/api/challenge/Pal", {"rated": "false", "days": "3", "keepAliveStream": "true"})
        days = json.loads(sent.readline())
        sent.close()
        with self.assertRaises(urllib.error.HTTPError) as answered:
            urllib.request.urlopen(urllib.request.Request(
                self.base + f"/api/challenge/{days['id']}/cancel", data=b"", method="POST"), timeout=WAIT)
        self.assertEqual(answered.exception.code, 504)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["out"], [days], "withdrawn only after the 504")
        time.sleep(1.5)
        self.assertEqual(self.request("GET", f"/api/challenge/{days['id']}/show")[1]["status"], "canceled")

    def test_an_incoming_challenge_is_listed_then_accepted(self):
        self.start(NO_GAME="1", INCOMING="stay", CLOCK="180+2")
        listed = self.request("GET", "/api/challenge")[1]["in"]
        self.assertEqual(len(listed), 1)
        challenge = listed[0]
        self.assertEqual((challenge["challenger"]["name"], challenge["destUser"]["id"], challenge["finalColor"],
                          challenge["direction"]), ("Opp", "me", "black", "in"), "Opp takes Black")
        self.assertEqual((challenge["timeControl"]["show"], challenge["speed"]), ("3+2", "blitz"))
        events = self.open_stream("/api/stream/event")
        self.assertEqual(self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"], challenge,
                         "the event stream sends it as it opens, as lila's does")
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept"), (200, {"ok": True}))
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["source"], start["color"]), (challenge["id"], "friend", "white"))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [])
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept")[0], 404)
        stream = self.open_stream(f"/api/board/game/stream/{challenge['id']}")
        self.assertEqual(json.loads(stream.readline())["clock"], {"initial": 180_000, "increment": 2_000})

    def test_an_incoming_challenge_is_declined_withdrawn_or_refused(self):
        self.start(NO_GAME="1", INCOMING="stay")
        challenge = self.request("GET", "/api/challenge")[1]["in"][0]
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/decline", b"reason=later"),
                         (200, {"ok": True}))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [])
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept")[0], 404)
        self.assertFalse(self.game.started)

        self.start(NO_GAME="1", INCOMING="0.3")
        events = self.open_stream("/api/stream/event")
        challenge = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        canceled = self.read_until(events, lambda line: line.get("type") == "challengeCanceled")["challenge"]
        self.assertEqual((canceled["id"], canceled["status"]), (challenge["id"], "canceled"))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [])
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/decline")[0], 404)

        self.start(INCOMING="stay")
        challenge = self.request("GET", "/api/challenge")[1]["in"][0]
        status, refused = self.request("POST", f"/api/challenge/{challenge['id']}/accept")
        self.assertEqual(status, 400, "one game per run")
        self.assertIn("NO_GAME", refused["error"])

    def test_an_incoming_challenge_held_back_comes_on_the_open_stream(self):
        self.start(NO_GAME="1", INCOMING="stay", INCOMING_AFTER="1")
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [], "not made yet")
        events = self.open_stream("/api/stream/event")
        challenge = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        self.assertEqual((challenge["challenger"]["name"], challenge["direction"]), ("Opp", "in"))
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [challenge], "listed once made")
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept"), (200, {"ok": True}))
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], challenge["id"])

        self.start(NO_GAME="1", INCOMING="0.3", INCOMING_AFTER="0.5")
        events = self.open_stream("/api/stream/event")
        challenge = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        canceled = self.read_until(events, lambda line: line.get("type") == "challengeCanceled")["challenge"]
        self.assertEqual(canceled["id"], challenge["id"], "withdrawn counting from its coming")

    def test_an_incoming_challenge_declined_is_told_to_the_decliner_as_lila_does(self):
        # lila's EventStream sends challengeDeclined to both players.
        self.start(NO_GAME="1", INCOMING="stay")
        events = self.open_stream("/api/stream/event")
        challenge = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/decline", b"reason=later"),
                         (200, {"ok": True}))
        declined = self.read_until(events, lambda line: line.get("type") == "challengeDeclined")["challenge"]
        self.assertEqual((declined["id"], declined["status"], declined["declineReasonKey"]),
                         (challenge["id"], "declined", "later"))
        self.assertEqual(declined["declineReason"], "This is not the right time for me, please ask again later.")
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "declined")

        self.start(NO_GAME="1", INCOMING="stay", ANSWER_FAILS="lost")
        events = self.open_stream("/api/stream/event")
        challenge = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", f"/api/challenge/{challenge['id']}/decline")
        declined = self.read_until(events, lambda line: line.get("type") == "challengeDeclined")["challenge"]
        self.assertEqual((declined["id"], declined["declineReasonKey"]), (challenge["id"], "generic"),
                         "a lost decline is told all the same")

    def test_an_incoming_challenges_answer_fails_as_actions_do(self):
        self.start(NO_GAME="1", INCOMING="stay", ANSWER_FAILS="429,lost")
        events = self.open_stream("/api/stream/event")
        challenge = self.request("GET", "/api/challenge")[1]["in"][0]
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept")[0], 429)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [challenge], "a refused accept leaves it")
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.request("POST", f"/api/challenge/{challenge['id']}/accept")
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], challenge["id"], "a lost accept starts the game all the same")
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "accepted")
        self.assertEqual(self.request("POST", f"/api/challenge/{challenge['id']}/accept")[0], 404)

        self.start(NO_GAME="1", INCOMING="stay", ANSWER_FAILS="gateway")
        challenge = self.request("GET", "/api/challenge")[1]["in"][0]
        with self.assertRaises(urllib.error.HTTPError) as answered:
            urllib.request.urlopen(urllib.request.Request(
                self.base + f"/api/challenge/{challenge['id']}/decline", data=b"", method="POST"), timeout=WAIT)
        self.assertEqual(answered.exception.code, 504)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [challenge], "declined only after the 504")
        time.sleep(1.5)
        self.assertEqual(self.request("GET", "/api/challenge")[1]["in"], [])
        self.assertEqual(self.request("GET", f"/api/challenge/{challenge['id']}/show")[1]["status"], "declined")
        self.assertFalse(self.game.started)

    def test_the_game_runs_on_the_clock_asked(self):
        self.start(CLOCK="90+3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(stream.readline())
        self.assertEqual((full["clock"], full["speed"], full["perf"]["name"]),
                         ({"initial": 90_000, "increment": 3_000}, "blitz", "Blitz"))
        self.assertEqual((full["state"]["wtime"], full["state"]["winc"]), (81_000, 3_000))
        playing = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual((playing["speed"], playing["secondsLeft"]), ("blitz", 81))
        status, _ = self.request("POST", "/api/challenge/Opp", b"rated=false&clock.limit=90&clock.increment=3")
        self.assertEqual(status, 400, "one game per run: a Rematch is refused")

    def test_the_clocks_run_once_each_side_has_moved_and_a_flag_ends_the_game(self):
        self.start(CLOCK="2+1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["state"]["wtime"], 1_800)
        # White thinks 300 ms over the first move: lila charges nothing and
        # adds no increment before ply 2. The ply-2 frame is sent as White's
        # clock starts, so a loaded machine may take a few ms off White.
        time.sleep(0.3)
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        state = self.read_until(stream, self.played(2))
        self.assertEqual(state["btime"], 1_800, "lila starts the clocks at ply 2")
        self.assertGreater(state["wtime"], 1_700, "lila starts the clocks at ply 2")
        self.assertLessEqual(state["wtime"], 1_800)
        time.sleep(0.3)
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        state = self.read_until(stream, self.played(3))
        self.assertAlmostEqual(state["wtime"], 1_800 - 300 + 1_000, delta=150, msg="this turn charged, increment added")
        state = self.read_until(stream, self.played(4))
        self.assertAlmostEqual(state["btime"], 1_800 - 50 + 1_000, delta=150)
        flagged = time.monotonic()
        ended = self.read_until(stream, lambda line: line.get("status") != "started")
        self.assertAlmostEqual(time.monotonic() - flagged, 2.5, delta=0.4)
        self.assertEqual((ended["status"], ended["winner"], ended["wtime"]), ("outoftime", "black", 0))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/g1f3")[0], 400)

    def test_a_correspondence_game_gives_each_move_its_days(self):
        self.start(CLOCK="3d")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(stream.readline())
        self.assertNotIn("clock", full)
        self.assertEqual((full["daysPerTurn"], full["speed"], full["perf"]["name"]), (3, "correspondence", "Correspondence"))
        self.assertAlmostEqual(full["state"]["wtime"], 259_200_000, delta=1_000)
        time.sleep(0.3)
        self.assertLess(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]["secondsLeft"], 259_200,
                        "lila's correspondence clock runs from the start")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        state = self.read_until(stream, self.played(1))
        self.assertEqual((state["wtime"], state["winc"], state["binc"]), (259_200_000, 0, 0), "a move earns its days afresh")
        self.assertAlmostEqual(state["btime"], 259_200_000, delta=1_000)
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["daysPerTurn"], export["speed"]), (3, "correspondence"))
        self.assertNotIn("clock", export)

    def test_a_game_on_a_clock_is_exported_with_each_moves_time_left(self):
        self.start(OPPONENT_MOVES="e7e5,b8c6", TAKEBACK_ANSWERS="yes")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        for ply, move in enumerate(["e2e4", "g1f3"]):
            self.request("POST", f"/api/board/game/StandIn1/move/{move}")
            self.read_until(stream, self.played(2 * ply + 2))
        clocks = self.request("GET", "/game/export/StandIn1?clocks=true")[1]["clocks"]
        self.assertEqual(len(clocks), 4, "one entry a ply")
        self.assertEqual(clocks[:2], [59_000, 59_000], "lila's clocks start at ply 2, ten seconds down")
        self.assertLessEqual(clocks[2], 59_000)
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.read_until(stream, self.played(2))
        self.assertEqual(self.request("GET", "/game/export/StandIn1?clocks=true")[1]["clocks"], clocks[:2],
                         "a takeback takes its plies' times back too")
        self.request("POST", "/api/board/game/StandIn1/resign")
        self.assertNotIn("clocks", self.history()[0], "lila's user games list them only when asked")
        self.assertEqual(self.history("&clocks=true")[0]["clocks"], clocks[:2])

    def test_save_pgn_reads_lilas_pgn_with_its_game_id_and_each_moves_clock(self):
        import chess.pgn
        self.start(OPPONENT_MOVES="e7e5", OPPONENT_RESIGNS="3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/g1f3")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        path = "/game/export/StandIn1?clocks=true&evals=true&opening=true&literate=true"
        clocks = self.request("GET", path)[1]["clocks"]
        asked = urllib.request.Request(self.base + path, headers={"Accept": "application/x-chess-pgn"})
        with urllib.request.urlopen(asked, timeout=WAIT) as response:
            media_type = response.headers.get("content-type").split(";")[0]
            text = response.read().decode()
        self.assertEqual(media_type, "application/x-chess-pgn", "the app saves only what Lichess names PGN")
        game = chess.pgn.read_game(io.StringIO(text))
        self.assertEqual(game.errors, [])
        self.assertEqual((game.headers["GameId"], game.headers["Result"], game.headers["TimeControl"]),
                         ("StandIn1", "1-0", "600+0"), "the app checks GameId against the game it asked for")
        self.assertEqual([move.uci() for move in game.mainline_moves()], ["e2e4", "e7e5", "g1f3"])
        self.assertEqual([round(node.clock()) for node in game.mainline()], [clock // 100 for clock in clocks])

    def test_save_pgn_of_a_game_from_a_position_names_its_variant_and_start(self):
        import chess.pgn
        fen = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        self.start(FEN=fen, OPPONENT_RESIGNS="1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/a7a8q")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        asked = urllib.request.Request(self.base + "/game/export/StandIn1?clocks=true", headers={"Accept": "application/x-chess-pgn"})
        with urllib.request.urlopen(asked, timeout=WAIT) as response:
            game = chess.pgn.read_game(io.StringIO(response.read().decode()))
        self.assertEqual(game.errors, [])
        self.assertEqual((game.headers["Variant"], game.headers["FEN"], game.headers["SetUp"]), ("From Position", fen, "1"),
                         "lila names the variant and the start, so the moves replay from it")
        self.assertEqual(game.board().fen(), fen)
        self.assertEqual([move.uci() for move in game.mainline_moves()], ["a7a8q"])

    def test_an_analysed_game_judges_a_move_that_loses_material(self):
        self.start(ANALYSIS="1", OPPONENT_MOVES="e7e5,b7a6")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        for ply, move in enumerate(["e2e4", "f1a6"]):
            self.request("POST", f"/api/board/game/StandIn1/move/{move}")
            self.read_until(stream, self.played(2 * ply + 2))
        export = self.request("GET", "/game/export/StandIn1?evals=true")[1]
        analysis = export["analysis"]
        self.assertEqual(len(analysis), 4, "one entry a ply")
        self.assertEqual(export["players"]["white"]["analysis"], {"inaccuracy": 0, "mistake": 0, "blunder": 1, "acpl": 150})
        self.assertEqual(export["players"]["black"]["analysis"], {"inaccuracy": 0, "mistake": 0, "blunder": 0, "acpl": 0})
        self.assertEqual([line["eval"] for line in analysis], [0, 0, -300, -300])
        judged = analysis[2]
        self.assertEqual(judged["judgment"]["name"], "Blunder")
        self.assertNotEqual(judged["best"], "f1a6")
        self.assertEqual(judged["judgment"]["comment"], f"Blunder. {judged['variation']} was best.")
        self.assertEqual([("judgment" in line) for line in analysis], [False, False, True, False],
                         "taking the bishop back costs Black nothing")
        self.request("POST", "/api/board/game/StandIn1/resign")
        row = self.history()[0]
        self.assertNotIn("analysis", row)
        self.assertNotIn("analysis", row["players"]["white"], "lila's user games summarise it only when asked")
        self.assertEqual(self.history("&evals=true")[0]["analysis"], analysis)
        summarised = self.history("&accuracy=true")[0]
        self.assertNotIn("analysis", summarised)
        self.assertEqual(summarised["players"]["white"]["analysis"], export["players"]["white"]["analysis"])

    def test_an_unanalysed_game_is_exported_with_no_analysis(self):
        self.start()
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        export = self.request("GET", "/game/export/StandIn1?evals=true")[1]
        self.assertNotIn("analysis", export)
        self.assertNotIn("analysis", export["players"]["white"])

    def test_the_opponent_plays_the_moves_given_and_resigns_at_the_ply_given(self):
        self.start(OPPONENT_MOVES="e7e5,b8c6,g8f6")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        for ply, move in enumerate(["e2e4", "f1c4", "d1h5", "h5f7"]):
            self.request("POST", f"/api/board/game/StandIn1/move/{move}")
            self.read_until(stream, self.played(2 * ply + (1 if move == "h5f7" else 2)))
        self.assertEqual(self.game.moves, "e2e4 e7e5 f1c4 b8c6 d1h5 g8f6 h5f7".split())
        self.assertEqual((self.game.status, self.game.winner), ("mate", "white"))

        self.start(OPPONENT_MOVES="e7e5,d8h4")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/f2f3")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/g2g4")
        ended = self.read_until(stream, self.played(4))
        self.assertEqual((ended["status"], ended["winner"]), ("mate", "black"), "Opp can mate the player")

        self.start(OPPONENT_RESIGNS="3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        ended = self.read_until(stream, lambda line: line.get("status") != "started")
        self.assertEqual((ended["status"], ended["winner"], len(ended["moves"].split())), ("resign", "white", 3))

    def test_a_game_from_a_position_starts_there_and_ends_as_lila_ends_it(self):
        fen = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        self.start(FEN=fen, OPPONENT_MOVES="h8g7")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(stream.readline())
        self.assertEqual((full["initialFen"], full["variant"]["key"]), (fen, "fromPosition"))
        listed = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual((listed["fen"], listed["variant"]["key"]), (fen, "fromPosition"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 400, "no pawn on e2")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/a7a8q")[0], 200)
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/resign")
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["variant"], export["initialFen"], export["moves"]), ("fromPosition", fen, "a8=Q+ Kg7"))

        self.start(FEN="7k/8/6Q1/8/8/8/8/K7 w - - 0 1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/g6f7")
        ended = self.read_until(stream, self.played(1))
        self.assertEqual((ended["status"], "winner" in ended), ("stalemate", False))

        self.start(FEN="7k/8/8/8/8/8/1p6/K7 w - - 0 1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/a1b2")
        ended = self.read_until(stream, self.played(1))
        self.assertEqual((ended["status"], "winner" in ended), ("draw", False), "bare kings")

        self.start(FEN="7k/8/8/8/8/8/8/KR6 w - - 99 60")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/b1b2")
        ended = self.read_until(stream, self.played(1))
        self.assertEqual((ended["status"], "winner" in ended), ("draw", False), "fifty moves, as lila counts them")

        with self.assertRaises(ValueError):
            load_standin().Game({"FEN": "7k/8/8/8/8/8/8/K7 b - - 0 1"})

    def test_a_chess960_game_castles_the_king_onto_its_rook(self):
        fen = "qnrbbnkr/pppppppp/8/8/8/8/PPPPPPPP/QNRBBNKR w KQkq - 0 1"
        self.start(VARIANT="chess960", FEN=fen, OPPONENT_MOVES="f8g6,g8h8")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(stream.readline())
        self.assertEqual((full["initialFen"], full["variant"]["key"]), (fen, "chess960"))
        listed = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual(listed["variant"]["key"], "chess960")
        self.request("POST", "/api/board/game/StandIn1/move/f1g3")
        self.read_until(stream, self.played(2))
        # O-O with the king on g1 is the king onto the h1 rook, the king staying put.
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/g1h1")[0], 200)
        state = self.read_until(stream, self.played(4))
        self.assertEqual(state["moves"], "f1g3 f8g6 g1h1 g8h8", "Opp castles king onto rook too")
        self.request("POST", "/api/board/game/StandIn1/resign")
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["variant"], export["initialFen"], export["moves"]),
                         ("chess960", fen, "Ng3 Ng6 O-O O-O"))

        self.start(VARIANT="chess960")
        full = json.loads(self.open_stream("/api/board/game/stream/StandIn1").readline())
        self.assertEqual(full["initialFen"], "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
        with self.assertRaises(ValueError):
            load_standin().Game({"VARIANT": "chess960", "FEN": "7k/8/8/8/8/8/8/K7 w - - 0 1"})

    def test_reviews_lookups_answer_as_lila_does(self):
        start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        quote = urllib.parse.quote
        self.start(LOOKUP_FAILS="429")
        self.assertEqual(self.request("GET", f"/api/cloud-eval?fen={quote(start)}&multiPv=1")[0], 429)
        status, cloud = self.request("GET", f"/api/cloud-eval?fen={quote(start.replace(' ', '_'))}&multiPv=1")
        self.assertEqual((status, cloud["fen"], cloud["pvs"][0]["cp"]), (200, start, 20), "lila echoes the FEN")
        board = chess.Board(start)
        for uci in cloud["pvs"][0]["moves"].split():
            board.push_uci(uci)
        mate = self.request("GET", f"/api/cloud-eval?fen={quote('6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1')}")[1]
        self.assertEqual(mate["pvs"], [{"moves": "a1a8", "mate": 1}])

        status, masters = self.request("GET", f"/explorer/masters?fen={quote(start)}&play=e2e4,e7e5&moves=12")
        self.assertEqual((status, masters["opening"]), (200, {"eco": "C20", "name": "King's Pawn Game"}))
        games = [move["white"] + move["draws"] + move["black"] for move in masters["moves"]]
        self.assertEqual(games, sorted(games, reverse=True))
        self.assertEqual(masters["white"] + masters["draws"] + masters["black"], sum(games))
        castles = self.request("GET", f"/explorer/lichess?fen={quote('4k3/8/8/8/8/8/8/4K2R w K - 0 1')}")[1]
        self.assertIn(("e1h1", "O-O"), [(move["uci"], move["san"]) for move in castles["moves"]], "king onto rook")
        chess960 = "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBB1KR w KQkq - 2 2"
        status, after = self.request("GET", f"/explorer/lichess?fen={quote(chess960)}&play=g1h1&variant=chess960")
        self.assertEqual((status, after["moves"][0]["uci"]), (200, "g8h8"))
        self.assertEqual(self.request("GET", "/explorer/lichess?fen=nonsense")[0], 400)

        self.start(CLOUD_EVAL="1", EXPLORER="none")
        self.assertEqual(self.request("GET", f"/api/cloud-eval?fen={quote(start)}")[0], 200)
        later = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        self.assertEqual(self.request("GET", f"/api/cloud-eval?fen={quote(later)}"),
                         (404, {"error": "No cloud evaluation available for that position"}), "past move 1")
        empty = self.request("GET", f"/explorer/lichess?fen={quote(start)}")[1]
        self.assertEqual((empty["moves"], empty["white"] + empty["draws"] + empty["black"]), ([], 0))
        self.start(CLOUD_EVAL="none")
        self.assertEqual(self.request("GET", f"/api/cloud-eval?fen={quote(start)}")[0], 404)

    def history(self, query=""):
        request = urllib.request.Request(f"{self.base}/api/games/user/Me?max=10&moves=true&lastFen=true{query}",
                                         headers={"Accept": "application/x-ndjson"})
        with urllib.request.urlopen(request, timeout=WAIT) as response:
            self.assertEqual(response.headers["content-type"], "application/x-ndjson")
            return self.lines(response)

    def test_home_history_and_export_reads_fail_as_told(self):
        # PLAYING_FAILS answers the first reads of Home's list, HISTORY_FAILS
        # the first History reads and EXPORT_FAILS the first exports, the
        # game's or one over's; a read carries nothing out.
        self.start(PLAYING_FAILS="503:9", HISTORY_FAILS="503:7,drop", EXPORT_FAILS="429,503:4", GAMES="2",
                   OPPONENT_RESIGNS="1", PAIR_AFTER="0.1")

        def status(path):
            # The status and the wait its Retry-After names, if any.
            try:
                urllib.request.urlopen(self.base + path, timeout=WAIT).close()
            except urllib.error.HTTPError as error:
                return error.code, error.headers.get("retry-after")
            return 200, None
        self.assertEqual(status("/api/account/playing?nb=50"), (503, "9"))
        self.assertEqual([game["gameId"] for game in self.request("GET", "/api/account/playing?nb=50")[1]
                          ["nowPlaying"]], ["StandIn1"], "the fault is spent")
        self.assertEqual(status("/api/games/user/Me?max=10"), (503, "7"))
        with self.assertRaises((urllib.error.URLError, ConnectionError, http.client.HTTPException)):
            self.history()
        self.assertEqual(status("/game/export/StandIn1"), (429, None), "lila's 429 names no wait")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        sent = self.post_stream("/api/challenge/Opp", {"rated": "false", "keepAliveStream": "true"})
        self.assertEqual(self.lines(sent)[-1], {"done": "accepted"})
        self.assertEqual(status("/game/export/StandIn1"), (503, "4"), "the game over's export takes the next fault")
        self.assertEqual([row["id"] for row in self.history()], ["StandIn1"], "the faults are spent")
        self.assertEqual(self.request("GET", "/game/export/StandIn1")[1]["id"], "StandIn1")

    def test_a_finished_game_is_in_the_history(self):
        self.start(OPPONENT_RESIGNS="1")
        self.assertEqual(self.history(), [], "a game in progress is not history yet")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        [row] = self.history()
        self.assertEqual((row["id"], row["status"], row["winner"], row["moves"], row["speed"]),
                         ("StandIn1", "resign", "white", "e4", "rapid"))
        self.assertEqual(row["lastFen"], "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        self.assertGreater(row["lastMoveAt"], row["createdAt"])
        self.assertEqual(self.history("&rated=true"), [], "the game is casual")
        self.assertEqual(self.history("&color=black"), [], "the player had White")
        self.assertEqual(self.history(f"&until={row['createdAt']}"), [], "until is exclusive")
        self.assertEqual(len(self.history("&color=white&rated=false")), 1)

    def test_with_games_the_next_request_starts_the_next_and_the_one_over_keeps_its_routes(self):
        # GAMES plays that many in a run: once a game is over, the next
        # request (a Rematch, say) starts the next, and the one over keeps
        # its routes under its ID, as lila keeps any game over.
        self.start(GAMES="2", OPPONENT_RESIGNS="1", PAIR_AFTER="0.1", OPPONENT_SAYS_AFTER="1.5:gg")
        events = self.open_stream("/api/stream/event")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        say = lambda game_id, text: self.request("POST", f"/api/board/game/{game_id}/chat",
                                                 urllib.parse.urlencode({"room": "player", "text": text}).encode())
        say("StandIn1", "Good game")
        sent = self.post_stream("/api/challenge/Opp", {"rated": "false", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual(start["id"], challenge["id"])
        self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]["gameId"],
                         challenge["id"])

        # Opp's line typed after the first game's end, once the next has
        # begun, is in the first game's room, and no other.
        chat = lambda game_id: [(line["user"], line["text"])
                                for line in self.request("GET", f"/api/board/game/{game_id}/chat")[1]]
        self.assertEqual(chat("StandIn1"), [("me", "Good game")], "the next game began before Opp's line")
        deadline = time.monotonic() + WAIT
        while time.monotonic() < deadline and len(chat("StandIn1")) < 2:
            time.sleep(0.05)
        self.assertEqual(chat("StandIn1"), [("me", "Good game"), ("opp", "gg")])
        self.assertEqual(chat(challenge["id"]), [])
        say("StandIn1", "Thanks")
        self.assertEqual(chat("StandIn1")[-1], ("me", "Thanks"), "lila takes chat after the end")

        # Its board stream sends its gameFull and ends; its export and
        # public stream are its own; a move on it is refused.
        old = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(old.readline())
        self.assertEqual((full["id"], full["state"]["status"], full["state"]["moves"]), ("StandIn1", "resign", "e2e4"))
        self.assertEqual(old.read().strip(), b"")
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["id"], export["status"], export["moves"]), ("StandIn1", "resign", "e4"))
        public = json.loads(self.open_stream("/api/stream/game/StandIn1").readline())
        self.assertEqual((public["id"], public["status"]["name"]), ("StandIn1", "resign"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/d2d4")[0], 400)

        # The next plays from its start, on its own streams.
        board = self.open_stream(f"/api/board/game/stream/{challenge['id']}")
        fresh = json.loads(board.readline())
        self.assertEqual((fresh["id"], fresh["state"]["moves"], fresh["state"]["status"]),
                         (challenge["id"], "", "started"))
        self.assertEqual(fresh["createdAt"] - full["createdAt"], 3_600_000, "an hour after the last began")
        self.request("POST", f"/api/board/game/{challenge['id']}/move/d2d4")
        self.read_until(board, lambda line: line.get("status") == "resign")
        self.assertEqual([(row["id"], row["moves"]) for row in self.history()],
                         [(challenge["id"], "d4"), ("StandIn1", "e4")], "newest first")
        self.assertEqual([row["id"] for row in self.history(f"&until={fresh['createdAt']}")], ["StandIn1"])

        # Both are played: a third is refused.
        status, refused = self.request("POST", "/api/challenge/ai", b"level=1")
        self.assertEqual(status, 400)
        self.assertIn("GAMES", refused["error"])

    def test_a_second_seek_game_takes_the_next_number(self):
        self.start(NO_GAME="1", GAMES="2", OPPONENT_RESIGNS="1")
        self.assertEqual(self.request("POST", "/api/challenge/ai", b"level=1")[1]["id"], "StandIn1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, lambda line: line.get("status") == "resign")
        self.assertEqual(self.request("POST", "/api/challenge/ai", b"level=2")[1]["id"], "StandIn2")
        self.assertEqual(self.request("GET", "/game/export/StandIn1")[1]["players"]["black"], {"aiLevel": 1})
        self.assertEqual(self.request("GET", "/game/export/StandIn2")[1]["players"]["black"], {"aiLevel": 2})

    def test_the_player_takes_the_side_asked_and_opp_opens_against_black(self):
        # lila pairs a seek or challenge for a side only on that side: the
        # app takes a lobby start on the other side for someone else's.
        self.start(NO_GAME="1", GAMES="2", PAIR_AFTER="0.1", OPPONENT_MOVES="e2e4,g1f3", OPPONENT_RESIGNS="4")
        events = self.open_stream("/api/stream/event")
        seek = self.post_stream("/api/board/seek", {"rated": "false", "time": "10", "increment": "0", "color": "black"})
        self.assertEqual(self.lines(seek), [])
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["color"], start["isMyTurn"]), ("StandIn1", "black", False))
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        full = json.loads(stream.readline())
        self.assertEqual((full["white"]["id"], full["black"]["id"]), ("opp", "me"))
        self.read_until(stream, self.played(1))
        listed = self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"][0]
        self.assertEqual((listed["color"], listed["isMyTurn"], listed["lastMove"]), ("black", True, "e2e4"))
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/move/e2e4")[0], 400, "White's move")
        self.request("POST", "/api/board/game/StandIn1/move/e7e5")
        self.read_until(stream, self.played(3))
        # lila names the side in its system lines and flags.
        self.request("POST", "/api/board/game/StandIn1/draw/yes")
        self.assertEqual(self.read_until(stream, lambda line: line.get("username") == "lichess")["text"],
                         "Black offers draw")
        self.request("POST", "/api/board/game/StandIn1/move/b8c6")
        ended = self.read_until(stream, lambda line: line.get("status") == "resign")
        self.assertEqual((ended["winner"], ended["moves"]), ("black", "e2e4 e7e5 g1f3 b8c6"))
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["players"]["black"]["user"]["id"], export["players"]["white"]["user"]["id"]),
                         ("me", "opp"))
        self.assertEqual([row["id"] for row in self.history("&color=black")], ["StandIn1"])
        self.assertEqual(self.history("&color=white"), [])

        # A Rematch asks for the other side; a challenge leaving the side to
        # Lichess gets White.
        sent = self.post_stream("/api/challenge/Opp", {"rated": "false", "color": "white", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual((challenge["color"], challenge["finalColor"]), ("white", "white"))
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["color"], start["isMyTurn"]), (challenge["id"], "white", True))
        full = json.loads(self.open_stream(f"/api/board/game/stream/{challenge['id']}").readline())
        self.assertEqual((full["white"]["id"], full["black"]["id"]), ("me", "opp"))

    def test_player_color_gives_the_first_game_to_black(self):
        self.start(PLAYER_COLOR="black", OPPONENT_MOVES="d2d4,c2c4", TAKEBACK_ANSWERS="yes")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["black"]["id"], "me")
        self.read_until(stream, self.played(1))
        status, refused = self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        self.assertEqual(status, 400, "Opp's move is no move of the player's to take back")
        self.request("POST", "/api/board/game/StandIn1/move/d7d5")
        self.read_until(stream, self.played(3))
        # A takeback on the player's turn goes back over Opp's reply too.
        self.request("POST", "/api/board/game/StandIn1/takeback/yes")
        back = self.read_until(stream, self.played(1))
        self.assertEqual(back["moves"], "d2d4")
        self.assertEqual(self.request("GET", "/api/board/game/StandIn1/chat")[1][-1],
                         {"text": "White accepts takeback", "user": "lichess"})
        self.request("POST", "/api/board/game/StandIn1/resign")
        self.assertEqual(self.read_until(stream, lambda line: line.get("status") == "resign")["winner"], "white")
        with self.assertRaises(ValueError):
            load_standin().Game({"PLAYER_COLOR": "green"})

    def test_giving_time_adds_to_opps_clock_with_a_notice_no_read_keeps(self):
        # lila's apiAddTime: Opp's clock gets 5 to 60 s, the volatile notice
        # is on the stream in the player room but never in the chat read, and
        # a game over refuses it.
        self.start(REPLY_AFTER="1")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        before = json.loads(stream.readline())["state"]["btime"]
        for asked, given in ((15, 15), (1, 5), (100, 60)):
            self.assertEqual(self.request("POST", f"/api/round/StandIn1/add-time/{asked}")[0], 200)
            notice = self.read_until(stream, lambda line: line.get("type") == "chatLine")
            self.assertEqual((notice["username"], notice["room"], notice["text"]),
                             ("lichess", "player", f"Black + {given} seconds"))
            state = self.read_until(stream, lambda line: line.get("type") == "gameState")
            self.assertEqual(state["btime"], before + given * 1000)
            before = state["btime"]
        self.assertEqual(self.request("GET", "/api/board/game/StandIn1/chat")[1], [])
        # Opp's running turn keeps what it has spent.
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(stream, self.played(2))
        self.request("POST", "/api/board/game/StandIn1/move/d2d4")
        spent = self.read_until(stream, self.played(3))["btime"]
        time.sleep(0.1)
        self.request("POST", "/api/round/StandIn1abcd/add-time/15")
        given = self.read_until(stream, lambda line: line.get("type") == "gameState")
        # Before Opp's reply, a second after the move: less what Opp spent.
        self.assertEqual(len(given["moves"].split()), 3)
        self.assertTrue(spent + 14000 < given["btime"] <= spent + 15000 - 100, (spent, given["btime"]))
        self.request("POST", "/api/board/game/StandIn1/resign")
        self.assertEqual(self.request("POST", "/api/round/StandIn1/add-time/15"),
                         (400, {"error": "This game doesn't allow giving time"}))
        self.assertEqual(self.request("POST", "/api/round/Nowhere1/add-time/15")[0], 404)

    def test_the_board_stream_is_cut_once(self):
        self.start(DROP_STREAM_AFTER="0.3")
        stream = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(stream.readline())["type"], "gameFull")
        started = time.monotonic()
        with self.assertRaises(Exception):
            # A cut chunked response: no end chunk, so reading fails.
            while time.monotonic() - started < WAIT:
                if not stream.readline():
                    raise ConnectionError("the stream ended")
        self.assertLess(time.monotonic() - started, 2)
        again = self.open_stream("/api/board/game/stream/StandIn1")
        self.assertEqual(json.loads(again.readline())["type"], "gameFull")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(again, self.played(2))


    def test_a_games_end_is_sent_as_game_finish_and_opp_offers_a_rematch_as_lila_does(self):
        # lila's FinishGame reaches the event stream as gameFinish; its
        # RematchOffer as a challenge on the next game's ID, naming the game
        # over, which no challenge read lists.
        self.start(GAMES="2", OPPONENT_RESIGNS="1", OPPONENT_REMATCH="0.2")
        events = self.open_stream("/api/stream/event")
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertEqual((finish["id"], finish["status"]["name"], finish["winner"]), ("StandIn1", "resign", "white"))
        offer = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
        self.assertEqual((offer["id"], offer["rematchOf"], offer["challenger"]["id"], offer["destUser"]["id"]),
                         ("StandIn2", "StandIn1", "opp", "me"))
        self.assertEqual(offer["finalColor"], "white", "Opp takes the player's side")
        self.assertEqual(self.request("GET", "/api/challenge")[1], {"in": [], "out": []})
        self.assertEqual(self.request("GET", "/api/challenge/StandIn2/show")[0], 404)
        self.assertEqual(self.request("POST", "/api/challenge/StandIn2/accept"), (200, {"ok": True}))
        start = self.read_until(events, lambda line: line.get("type") == "gameStart")["game"]
        self.assertEqual((start["id"], start["color"]), ("StandIn2", "black"))
        self.assertEqual(self.request("POST", "/api/challenge/StandIn2/accept")[0], 404, "taken")

    def test_opps_rematch_offer_taken_back_or_declined_sends_nothing_and_cannot_be_accepted(self):
        # lila's Rematcher.no drops the offer before EventStream looks it
        # up, so neither a decline nor a withdrawal is told; a game begun
        # otherwise takes it away too (here only: its ID is the next game's).
        for answer in ("withdraw", "decline", "another game"):
            with self.subTest(answer):
                self.start(GAMES="3", OPPONENT_RESIGNS="1",
                           OPPONENT_REMATCH="0.1:0.3" if answer == "withdraw" else "0.1")
                events = self.open_stream("/api/stream/event")
                self.request("POST", "/api/board/game/StandIn1/move/e2e4")
                offer = self.read_until(events, lambda line: line.get("type") == "challenge")["challenge"]
                if answer == "decline":
                    self.assertEqual(self.request("POST", f"/api/challenge/{offer['id']}/decline"),
                                     (200, {"ok": True}))
                elif answer == "withdraw":
                    deadline = time.monotonic() + WAIT
                    while time.monotonic() < deadline and self.game.rematch_offer is not None:
                        time.sleep(0.05)
                else:
                    status, started = self.request("POST", "/api/challenge/ai", b"level=1")
                    self.assertEqual((status, started["id"]), (201, "StandIn2"))
                self.assertIsNone(self.game.rematch_offer)
                self.assertEqual(self.request("POST", f"/api/challenge/{offer['id']}/accept")[0], 404)
                if answer != "another game":
                    self.assertEqual(self.request("GET", "/api/account/playing?nb=50")[1]["nowPlaying"], [])
                    status, started = self.request("POST", "/api/challenge/ai", b"level=1")
                    self.assertEqual((status, started["id"]), (201, "StandIn2"), "the next game is still to play")


    def test_a_rated_game_moves_the_players_rating_as_lila_tells_it(self):
        # lila's ownerPreview (gameFinish) and its exports carry the rating
        # change of a rated game; the account then has the new rating.
        self.start(RATED="12,-9,-1", GAMES="3", OPPONENT_RESIGNS="1", PAIR_AFTER="0.1")
        events = self.open_stream("/api/stream/event")
        full = json.loads(self.open_stream("/api/board/game/stream/StandIn1").readline())
        self.assertEqual((full["rated"], full["white"]["rating"]), (True, 1605))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertEqual((finish["rated"], finish["rating"], finish["ratingDiff"], finish["opponent"]["ratingDiff"]),
                         (True, 1605, 12, -12))
        rapid = self.request("GET", "/api/account")[1]["perfs"]["rapid"]
        self.assertEqual((rapid["rating"], rapid["games"]), (1617, 41))
        export = self.request("GET", "/game/export/StandIn1")[1]
        self.assertEqual((export["rated"], export["players"]["white"]["rating"],
                          export["players"]["white"]["ratingDiff"], export["players"]["black"]["ratingDiff"]),
                         (True, 1605, 12, -12))
        self.assertEqual([row["id"] for row in self.history("&rated=true")], ["StandIn1"])
        self.assertEqual(self.history("&rated=false"), [])

        # A casual challenge stays casual and moves nothing; the next rated
        # game begins from the new rating.
        sent = self.post_stream("/api/challenge/Opp", {"rated": "false", "keepAliveStream": "true"})
        casual = json.loads(sent.readline())
        self.assertFalse(casual["rated"])
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        board = self.open_stream(f"/api/board/game/stream/{casual['id']}")
        self.assertFalse(json.loads(board.readline())["rated"])
        self.request("POST", f"/api/board/game/{casual['id']}/move/e2e4")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertNotIn("ratingDiff", finish)
        self.assertEqual(self.request("GET", "/api/account")[1]["perfs"]["rapid"]["rating"], 1617)
        sent = self.post_stream("/api/challenge/Opp", {"rated": "true", "keepAliveStream": "true"})
        rated = json.loads(sent.readline())
        self.assertTrue(rated["rated"])
        self.assertEqual(self.lines(sent), [{"done": "accepted"}])
        board = self.open_stream(f"/api/board/game/stream/{rated['id']}")
        self.assertEqual(json.loads(board.readline())["white"]["rating"], 1617)

    def test_a_computer_game_is_never_rated(self):
        self.start(RATED="1", NO_GAME="1", OPPONENT_RESIGNS="1")
        events = self.open_stream("/api/stream/event")
        status, game = self.request("POST", "/api/challenge/ai", b"level=1&rated=true")
        self.assertEqual((status, game["rated"]), (201, False))
        self.assertFalse(json.loads(self.open_stream("/api/board/game/stream/StandIn1").readline())["rated"])
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertEqual((finish["rated"], "ratingDiff" in finish), (False, False))
        self.assertEqual(self.request("GET", "/api/account")[1]["perfs"]["rapid"]["rating"], 1605)

    def test_a_rated_chess960_game_moves_its_own_perf_as_lila_does(self):
        # lila's PerfKey rates Chess960 on its own perf at any speed, and a
        # perf with no games starts at 1500, provisional.
        self.start(VARIANT="chess960", RATED="1", GAMES="2", OPPONENT_RESIGNS="1", PAIR_AFTER="0.1")
        events = self.open_stream("/api/stream/event")
        self.assertNotIn("chess960", self.request("GET", "/api/account")[1]["perfs"])
        full = json.loads(self.open_stream("/api/board/game/stream/StandIn1").readline())
        self.assertEqual((full["speed"], full["perf"]["name"], full["white"]["rating"]), ("rapid", "Chess960", 1500))
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        finish = self.read_until(events, lambda line: line.get("type") == "gameFinish")["game"]
        self.assertEqual((finish["perf"], finish["rating"], finish["ratingDiff"]), ("chess960", 1500, 8))
        perfs = self.request("GET", "/api/account")[1]["perfs"]
        self.assertEqual((perfs["chess960"]["rating"], perfs["chess960"]["games"], perfs["chess960"]["prov"]),
                         (1508, 1, True))
        self.assertEqual((perfs["rapid"]["rating"], perfs["rapid"]["games"]), (1605, 40))
        self.assertEqual(self.request("GET", "/game/export/StandIn1")[1]["perf"], "chess960")
        sent = self.post_stream("/api/challenge/Opp", {"rated": "true", "variant": "chess960", "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual((challenge["variant"]["key"], challenge["perf"]["name"], challenge["challenger"]["rating"]),
                         ("chess960", "Chess960", 1508))

    def test_challenges_name_the_players_rating_when_made_and_the_variant_asked_for(self):
        self.start(RATED="1", GAMES="2", OPPONENT_RESIGNS="1", INCOMING="stay")
        events = self.open_stream("/api/stream/event")
        invite = lambda: self.request("GET", "/api/challenge")[1]["in"][0]
        self.assertEqual((invite()["destUser"]["rating"], invite()["perf"]["name"]), (1605, "Rapid"))
        self.open_stream("/api/board/game/stream/StandIn1").readline()
        self.request("POST", "/api/board/game/StandIn1/move/e2e4")
        self.read_until(events, lambda line: line.get("type") == "gameFinish")
        # lila keeps the ratings a challenge was made with (Challenger.Registered).
        self.assertEqual(invite()["destUser"]["rating"], 1605)
        sent = self.post_stream("/api/challenge/Opp", {"rated": "true", "clock.limit": "600", "clock.increment": "0",
                                                       "keepAliveStream": "true"})
        challenge = json.loads(sent.readline())
        self.assertEqual((challenge["variant"]["key"], challenge["perf"]["name"], challenge["challenger"]["rating"]),
                         ("standard", "Rapid", 1613))


if __name__ == "__main__":
    unittest.main()
