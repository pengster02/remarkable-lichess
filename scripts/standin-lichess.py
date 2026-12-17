#!/usr/bin/env python3
"""A stand-in Lichess for the AppLoad PC emulator.

For a backend built with the test-only `test-endpoint` feature, pointed here
with REMARKABLE_LICHESS_TEST_BASE_URL=http://127.0.0.1:PORT. It never talks
to lichess.org, and any token is accepted.

One made-up account, "Me", plays one rapid game, StandIn1, as White against
"Opp", served on the routes the router harness's `signed_in` fixture serves
(see docs/DEVELOPER_HANDOFF.md), and exported for Review as lila's JSON game
export does (moves in SAN). Opp answers each move after REPLY_AFTER seconds
with a legal move picked by python-chess. Every request is logged to stdout;
anything else answers 404, as Lichess does.

As on Lichess:
- A draw offer shows as the player's flag on the stream, and Opp's next move
  declines it.
- A takeback proposal is answered after a pause from TAKEBACK_ANSWERS
  (comma-separated yes/no, default "no,yes", then no). An accepted one goes
  back to before the player's last move, as lila's Rewind does.
- Resigning ends the game (status resign), and so does aborting before each
  side has moved (status aborted). Opp accepts no draw, and offers one only
  as OPPONENT_OFFERS below says.
- With OPPONENT_LEAVES set to a ply count, Opp leaves once that many plies are
  played: the game stream sends opponentGone every GONE_EVERY seconds
  (default 3), with claimWinInSeconds counting down from CLAIM_IN (default 6)
  to 0. lila's round ticks every 5 s, but a test-endpoint backend drops a
  notice not refreshed within 4 s, so the default resends sooner. Opp makes no
  more moves. claim-victory and claim-draw end the game as lila's rageQuit
  does: status timeout, with the claimer winning or no winner. lila refuses a
  claim on the player's own turn, and so does this stand-in.
- RULES (comma-separated lila game rules, such as noEarlyDraw) are served on
  the game's public stream, where the backend reads a friend game's rules.
  Under noEarlyDraw, draw offers and claim-draw are refused before ply 60.
- OPPONENT_OFFERS (comma-separated PLY:draw or PLY:takeback, such as
  "2:draw,4:takeback") has Opp offer a draw or propose a takeback with the
  move that brings the game to that ply, as Opp's flag on the stream (bdraw,
  btakeback). The player accepts with draw/yes or takeback/yes (a draw ends
  the game; a takeback goes back over Opp's move, which Opp then plays again)
  and declines with draw/no or takeback/no, or by moving, as lila's
  move does. As on lila, draw/no and takeback/no also withdraw the player's
  own offer.

- The player's chat (POST .../chat, room and text) is echoed on the board
  stream as lila does, the game over or not. OPPONENT_SAYS (PLY:text
  entries split by ";", such as "0:Hi there;2:Good luck") has Opp say a line
  with the move that brings the game to that ply; ply 0 as the board first
  opens.

Faults, to see how the app takes them:
- MOVE_FAILS (comma-separated, such as "429,500,drop,lost") takes the
  player's first legal moves, one entry each. An HTTP status answers the move
  with that status and plays none of it; Lichess answers 429 when it limits
  a client. "drop" hangs up on the move unanswered and does not play it;
  "lost" hangs up on it too, then plays it a second later, as when the
  answer is lost on the way back. Either way the app cannot tell from the
  answer whether the move was played.
- ACTION_FAILS does the same to the player's first game actions besides
  moves (draw, takeback, abort, resign and claims), one entry each; a "lost"
  one is carried out a second after the hang-up, if it still can be.
- CHAT_FAILS does the same to the player's first chat lines; a "lost" one
  is still echoed on the stream a second after the hang-up.
- DROP_STREAM_AFTER (seconds) cuts the board stream's connection once, that
  long after it opened, with no end to the response: the app has to notice
  and open it again.

Needs python-chess (pip install chess).

Usage: scripts/standin-lichess.py PORT
"""
import json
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
BOARD_STREAM = f"/api/board/game/stream/{GAME}"
PUBLIC_STREAM = f"/api/stream/game/{GAME}"
EVENT_STREAM = "/api/stream/event"
PERF = {"games": 40, "rating": 1500, "rd": 60, "prog": 10, "prov": False}
ROUTES = {
    "GET /api/account": {"id": "me", "username": "Me", "perfs": {
        "bullet": dict(PERF, rating=1410), "blitz": dict(PERF, rating=1532), "rapid": dict(PERF, rating=1605),
        "classical": dict(PERF, rating=1650), "correspondence": dict(PERF, rating=1700)}},
    "GET /api/challenge": {"in": [], "out": []},
    "GET /api/users/status": [],
    "GET /api/account/preferences": {"prefs": {"takeback": 3, "moretime": 2, "autoQueen": 2, "premove": True,
                                               "submitMove": 0, "confirmResign": 1}, "language": "en-GB"},
}
# lila Game.rulePreventsDraw: noEarlyDraw holds until ply 60.
EARLY_DRAW_PLIES = 60
# How long after hanging up a "lost" move, action or chat line (MOVE_FAILS,
# ACTION_FAILS, CHAT_FAILS) it is carried out: within the 5 s the board waits
# for a move on the stream.
LOST_AFTER = 1.0
REFUSED = "This action is not allowed"
# The game actions besides moves, which ACTION_FAILS takes.
ACTIONS = ("draw/yes", "draw/true", "draw/no", "draw/false", "takeback/yes", "takeback/true",
           "takeback/no", "takeback/false", "abort", "resign", "claim-victory", "claim-draw")


def env_float(name, default):
    return float(os.environ.get(name) or default)


def failures(environ, name):
    """Reads a MOVE_FAILS-style list: HTTP statuses, drop or lost."""
    found = []
    for failure in (environ.get(name) or "").split(","):
        failure = failure.strip()
        if failure:
            if failure not in ("drop", "lost") and not failure.isdigit():
                raise ValueError(f"{name}: {failure} is neither a status nor drop or lost")
            found.append(int(failure) if failure.isdigit() else failure)
    return found


class Game:
    """The one game's state, its open streams and the opponent's behaviour."""

    def __init__(self, environ=os.environ):
        self.lock = threading.Lock()
        self.board = chess.Board()
        self.moves = []
        self.flags = {"wdraw": False, "wtakeback": False, "bdraw": False, "btakeback": False}
        self.status = "started"
        self.winner = None
        self.departed = False
        self.reply_after = float(environ.get("REPLY_AFTER") or 1.5)
        self.answer_after = float(environ.get("ANSWER_AFTER") or 2.5)
        self.answers = [answer.strip() for answer in (environ.get("TAKEBACK_ANSWERS") or "no,yes").split(",")]
        leaves = environ.get("OPPONENT_LEAVES")
        self.leaves_after = int(leaves) if leaves else None
        self.claim_in = int(environ.get("CLAIM_IN") or 6)
        self.gone_every = float(environ.get("GONE_EVERY") or 3)
        self.rules = [rule for rule in (environ.get("RULES") or "").split(",") if rule]
        self.offers = {}
        for offer in (environ.get("OPPONENT_OFFERS") or "").split(","):
            if offer.strip():
                ply, kind = offer.strip().split(":")
                if kind not in ("draw", "takeback"):
                    raise ValueError(f"OPPONENT_OFFERS: {kind} is neither draw nor takeback")
                self.offers[int(ply)] = kind
        self.move_failures = failures(environ, "MOVE_FAILS")
        self.action_failures = failures(environ, "ACTION_FAILS")
        self.chat_failures = failures(environ, "CHAT_FAILS")
        drop = environ.get("DROP_STREAM_AFTER")
        self.drop_after = float(drop) if drop else None
        self.sayings = {}
        for saying in (environ.get("OPPONENT_SAYS") or "").split(";"):
            if saying.strip():
                ply, text = saying.split(":", 1)
                self.sayings[int(ply)] = text.strip()
        self.streams = {EVENT_STREAM: [], BOARD_STREAM: [], PUBLIC_STREAM: []}
        self.random = random.Random(7)

    # Lines, as the Board API streams them.
    def state_line(self):
        line = {"type": "gameState", "moves": " ".join(self.moves), "wtime": 590_000, "btime": 590_000,
                "winc": 0, "binc": 0, "status": self.status}
        line.update({flag: True for flag, on in self.flags.items() if on})
        if self.winner:
            line["winner"] = self.winner
        return line

    def game_full(self):
        return {"type": "gameFull", "id": GAME, "rated": False, "variant": {"key": "standard", "name": "Standard"},
                "speed": "rapid", "perf": {"name": "Rapid"}, "createdAt": 1_700_000_000_000,
                "clock": {"initial": 600_000, "increment": 0},
                "white": {"id": "me", "name": "Me", "rating": 1605},
                "black": {"id": "opp", "name": "Opp", "rating": 1580},
                "initialFen": "startpos", "state": self.state_line()}

    def export(self):
        board = chess.Board()
        sans = []
        for uci in self.moves:
            move = chess.Move.from_uci(uci)
            sans.append(board.san(move))
            board.push(move)
        game = {"id": GAME, "rated": False, "variant": "standard", "speed": "rapid", "perf": "rapid",
                "createdAt": 1_700_000_000_000, "status": self.status, "source": "friend",
                "players": {"white": {"user": {"name": "Me", "id": "me"}, "rating": 1605},
                            "black": {"user": {"name": "Opp", "id": "opp"}, "rating": 1580}},
                "moves": " ".join(sans), "clock": {"initial": 600, "increment": 0, "totalTime": 600}}
        if self.winner:
            game["winner"] = self.winner
        return game

    def public_game(self):
        return {"id": GAME, "rated": False, "variant": {"key": "standard"}, "speed": "rapid", "perf": "rapid",
                "source": "friend", "status": {"id": 20, "name": "started"}, "rules": self.rules}

    def playing(self):
        if self.status != "started":
            return {"nowPlaying": []}
        return {"nowPlaying": [{
            "gameId": GAME, "fullId": GAME + "abcd", "color": "white", "fen": self.board.fen(),
            "hasMoved": bool(self.moves), "isMyTurn": self.board.turn == chess.WHITE,
            "lastMove": self.moves[-1] if self.moves else "", "perf": "rapid", "speed": "rapid", "rated": False,
            "secondsLeft": 590, "source": "friend", "variant": {"key": "standard", "name": "Standard"},
            "opponent": {"id": "opp", "username": "Opp", "rating": 1580}}]}

    def push(self, path, line):
        data = (json.dumps(line) + "\n").encode()
        for writer in list(self.streams[path]):
            writer(data)

    def push_state(self):
        self.push(BOARD_STREAM, self.state_line())

    @staticmethod
    def chat_line(username, text, room="player"):
        return {"type": "chatLine", "room": room, "username": username, "text": text}

    def say(self, text, room):
        """The player's chat line, echoed on the board stream as lila does."""
        with self.lock:
            self.push(BOARD_STREAM, self.chat_line("Me", text, room))
        print(f"player says {text!r} in the {room} room", flush=True)

    def early_draw_refused(self):
        return "noEarlyDraw" in self.rules and len(self.moves) < EARLY_DRAW_PLIES

    def finish(self, status, winner=None):
        # lila's Game.finish keeps a standing offer on the final frame: the
        # flag is how an agreed draw is told from any other.
        self.status = status
        self.winner = winner

    def finish_if_over(self):
        if self.board.is_checkmate():
            self.finish("mate", "white" if self.board.turn == chess.BLACK else "black")
        elif self.board.is_game_over(claim_draw=False):
            self.finish("stalemate" if self.board.is_stalemate() else "draw")

    def play(self, move):
        """Plays the player's move (lock held); returns what follows it."""
        self.board.push(move)
        self.moves.append(move.uci())
        # A move declines what Opp offered.
        self.flags["bdraw"] = self.flags["btakeback"] = False
        self.finish_if_over()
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
        if command in ("draw/yes", "draw/true") and self.flags["bdraw"]:
            self.finish("draw")
            print("player accepts the draw", flush=True)
            return None, None
        if command in ("draw/yes", "draw/true"):
            if self.early_draw_refused():
                return REFUSED, None
            self.flags["wdraw"] = True
            return None, None
        if command in ("draw/no", "draw/false"):
            # lila's Drawer.no withdraws the player's own offer, or declines
            # Opp's.
            self.flags["wdraw"] = self.flags["bdraw"] = False
            return None, None
        if command in ("takeback/yes", "takeback/true") and self.flags["btakeback"]:
            # Back over Opp's move, which Opp then plays again.
            self.flags["btakeback"] = False
            self.board.pop()
            self.moves.pop()
            print(f"player accepts the takeback; moves now {' '.join(self.moves) or '-'}", flush=True)
            return None, self.after_player_move
        if command in ("takeback/yes", "takeback/true"):
            if not self.moves:
                return "No move to take back", None
            self.flags["wtakeback"] = True
            return None, lambda: threading.Thread(target=self.answer_takeback, daemon=True).start()
        if command in ("takeback/no", "takeback/false"):
            # As Takebacker.no: a withdrawal of the player's own proposal
            # leaves Opp nothing to answer.
            self.flags["wtakeback"] = self.flags["btakeback"] = False
            return None, None
        if command == "abort":
            # lila Game.abortable: before each side has moved.
            if len(self.moves) >= 2:
                return REFUSED, None
            self.finish("aborted")
            return None, None
        if command == "resign":
            self.finish("resign", "black")
            return None, None
        # claim-victory or claim-draw.
        victory = command == "claim-victory"
        # lila: the opponent long gone and on move; Game.drawable for a draw.
        if not self.departed or self.board.turn == chess.WHITE:
            return REFUSED, None
        if not victory and self.early_draw_refused():
            print("claim-draw refused: noEarlyDraw before ply 60", flush=True)
            return REFUSED, None
        self.finish("timeout", "white" if victory else None)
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
        if self.leaves_after is not None and len(self.moves) >= self.leaves_after:
            self.leave()
        else:
            threading.Thread(target=self.opponent_reply, daemon=True).start()

    def opponent_reply(self):
        time.sleep(self.reply_after)
        with self.lock:
            if self.status != "started" or self.board.turn != chess.BLACK:
                return
            move = self.random.choice(list(self.board.legal_moves))
            self.board.push(move)
            self.moves.append(move.uci())
            self.flags["wdraw"] = False
            self.finish_if_over()
            offer = self.offers.pop(len(self.moves), None) if self.status == "started" else None
            if offer:
                self.flags["b" + offer] = True
            self.push_state()
            saying = self.sayings.pop(len(self.moves), None)
            if saying:
                self.push(BOARD_STREAM, self.chat_line("Opp", saying))
            leaving = self.leaves_after is not None and len(self.moves) >= self.leaves_after
        print(f"opponent plays {move.uci()}" + (f" and offers a {offer}" if offer else "") +
              (f" and says {saying!r}" if saying else ""), flush=True)
        if leaving:
            self.leave()

    def leave(self):
        with self.lock:
            if self.departed or self.status != "started":
                return
            self.departed = True
        threading.Thread(target=self.send_departures, daemon=True).start()

    def send_departures(self):
        left = self.claim_in
        while True:
            with self.lock:
                if self.status != "started":
                    return
                self.push(BOARD_STREAM, {"type": "opponentGone", "gone": True, "claimWinInSeconds": left})
            print(f"opponent gone, claim in {left}", flush=True)
            time.sleep(self.gone_every)
            left = max(0, round(left - self.gone_every))

    def answer_takeback(self):
        time.sleep(self.answer_after)
        with self.lock:
            if not self.flags["wtakeback"]:
                return
            answer = self.answers.pop(0) if self.answers else "no"
            self.flags["wtakeback"] = False
            if answer == "yes":
                # Back to before the player's last move, Opp's reply included.
                count = 2 if self.board.turn == chess.WHITE and len(self.moves) >= 2 else 1
                for _ in range(count):
                    self.board.pop()
                    self.moves.pop()
            self.push_state()
        print(f"opponent answers takeback {answer}; moves now {' '.join(self.moves) or '-'}", flush=True)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    game = None

    def log_message(self, fmt, *args):
        print(f"{self.command} {self.path}", flush=True)

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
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

    def fail(self, failure, what, late):
        """Answers with a MOVE_FAILS, ACTION_FAILS or CHAT_FAILS entry; late
        carries out a lost one."""
        if failure in ("drop", "lost"):
            print(f"{what} hung up on unanswered", flush=True)
            if failure == "lost":
                threading.Timer(LOST_AFTER, late).start()
            return self.hang_up()
        print(f"{what} answered {failure}", flush=True)
        return self.reply(failure, {"error": "Too many requests" if failure == 429 else "Server error"})

    def stream(self, path, first=None):
        game = self.game
        self.send_response(200)
        self.send_header("content-type", "application/x-ndjson")
        self.send_header("transfer-encoding", "chunked")
        self.end_headers()
        gone = threading.Event()

        def write(data):
            try:
                self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
                self.wfile.flush()
            except OSError:
                gone.set()

        with game.lock:
            game.streams[path].append(write)
            if first is not None:
                write((json.dumps(first) + "\n").encode())
            # What Opp says at ply 0, it says as the board first opens.
            greeting = game.sayings.pop(0, None) if path == BOARD_STREAM else None
            if greeting:
                write((json.dumps(game.chat_line("Opp", greeting)) + "\n").encode())
            drop_after = game.drop_after if path == BOARD_STREAM else None
            if drop_after is not None:
                game.drop_after = None
        opened = time.monotonic()
        try:
            # Lichess keeps a quiet stream open with an empty line now and then.
            while not gone.wait(6 if drop_after is None else max(0, min(6, opened + drop_after - time.monotonic()))):
                if drop_after is not None and time.monotonic() >= opened + drop_after:
                    print(f"cutting {path}", flush=True)
                    self.close_connection = True
                    self.connection.shutdown(socket.SHUT_RDWR)
                    break
                write(b"\n")
        finally:
            with game.lock:
                game.streams[path].remove(write)

    def handle_any(self):
        game = self.game
        length = int(self.headers.get("content-length") or 0)
        body = self.rfile.read(length) if length else b""
        path = self.path.split("?")[0]
        key = f"{self.command} {path}"
        action = f"POST /api/board/game/{GAME}/"
        if key == "POST /api/token/test":
            token = body.decode().strip()
            return self.reply(200, {token: {"userId": "me", "scopes":
                                            "board:play,challenge:read,challenge:write,preference:read"}})
        if key == "GET /api/account/playing":
            with game.lock:
                return self.reply(200, game.playing())
        if key == f"GET {EVENT_STREAM}":
            return self.stream(EVENT_STREAM)
        if key == f"GET {BOARD_STREAM}":
            with game.lock:
                first = game.game_full()
            return self.stream(BOARD_STREAM, first)
        if key == f"GET {PUBLIC_STREAM}":
            with game.lock:
                first = game.public_game()
            return self.stream(PUBLIC_STREAM, first)
        if key == f"GET /game/export/{GAME}":
            with game.lock:
                return self.reply(200, game.export())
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
            if game.status != "started":
                return self.refuse("Not your turn, or game already over")
            if command.startswith("move/"):
                try:
                    move = chess.Move.from_uci(command[len("move/"):])
                    legal = game.board.turn == chess.WHITE and move in game.board.legal_moves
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
        self.reply(200, {"ok": True})
        if after:
            after()
        return None

    do_GET = do_POST = do_DELETE = handle_any


def serve(port, game=None):
    """Starts the stand-in on 127.0.0.1:port; returns the server and its game."""
    game = game or Game()
    handler = type("GameHandler", (Handler,), {"game": game})
    ThreadingHTTPServer.daemon_threads = True
    return ThreadingHTTPServer(("127.0.0.1", port), handler), game


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip().splitlines()[-1])
    server, _ = serve(int(sys.argv[1]))
    server.serve_forever()
