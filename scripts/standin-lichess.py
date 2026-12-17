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
  side has moved (status aborted). Opp never offers or accepts a draw.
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

Needs python-chess (pip install chess).

Usage: scripts/standin-lichess.py PORT
"""
import json
import os
import random
import sys
import threading
import time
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


def env_float(name, default):
    return float(os.environ.get(name) or default)


class Game:
    """The one game's state, its open streams and the opponent's behaviour."""

    def __init__(self, environ=os.environ):
        self.lock = threading.Lock()
        self.board = chess.Board()
        self.moves = []
        self.flags = {"wdraw": False, "wtakeback": False}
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

    def early_draw_refused(self):
        return "noEarlyDraw" in self.rules and len(self.moves) < EARLY_DRAW_PLIES

    def finish(self, status, winner=None):
        self.status = status
        self.winner = winner
        self.flags = dict.fromkeys(self.flags, False)

    def finish_if_over(self):
        if self.board.is_checkmate():
            self.finish("mate", "white" if self.board.turn == chess.BLACK else "black")
        elif self.board.is_game_over(claim_draw=False):
            self.finish("stalemate" if self.board.is_stalemate() else "draw")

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
            self.push_state()
            leaving = self.leaves_after is not None and len(self.moves) >= self.leaves_after
        print(f"opponent plays {move.uci()}", flush=True)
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

    def refuse(self, message="This action is not allowed"):
        return self.reply(400, {"error": message})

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
        try:
            # Lichess keeps a quiet stream open with an empty line now and then.
            while not gone.wait(6):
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
                game.board.push(move)
                game.moves.append(move.uci())
                game.finish_if_over()
                after = game.after_player_move if game.status == "started" else None
            elif command in ("draw/yes", "draw/true"):
                if game.early_draw_refused():
                    return self.refuse()
                game.flags["wdraw"] = True
                after = None
            elif command in ("takeback/yes", "takeback/true"):
                if not game.moves:
                    return self.refuse("No move to take back")
                game.flags["wtakeback"] = True
                after = lambda: threading.Thread(target=game.answer_takeback, daemon=True).start()
            elif command == "abort":
                # lila Game.abortable: before each side has moved.
                if len(game.moves) >= 2:
                    return self.refuse()
                game.finish("aborted")
                after = None
            elif command == "resign":
                game.finish("resign", "black")
                after = None
            elif command in ("claim-victory", "claim-draw"):
                victory = command == "claim-victory"
                # lila: the opponent long gone and on move; Game.drawable for a draw.
                if not game.departed or game.board.turn == chess.WHITE:
                    return self.refuse()
                if not victory and game.early_draw_refused():
                    print("claim-draw refused: noEarlyDraw before ply 60", flush=True)
                    return self.refuse()
                game.finish("timeout", "white" if victory else None)
                print(f"game ends by {'claimed victory' if victory else 'claimed draw'}", flush=True)
                after = None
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
