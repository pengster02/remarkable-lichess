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
WAIT = 5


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
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", body)[0], 200, "after the game too")
        self.assertEqual(self.request("POST", "/api/board/game/StandIn1/chat", b"room=player&text=")[0], 400)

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


if __name__ == "__main__":
    unittest.main()
