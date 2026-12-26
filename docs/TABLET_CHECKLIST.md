# Tablet checklist

The suites, monkeys, emulator passes and audits run on a PC. A few things
only a reMarkable can show. This page lists them as steps, each with what
should happen. The reasons and measurements behind each step are in
`DEVELOPER_HANDOFF.md`, under "Highest-value remaining work" and the round
named in brackets.

Note what each step showed, with the tablet model and firmware version,
and bring the notes back to the handoff.

## Before you start

1. Build, smoke-test the cross-built backend, and deploy:

   ```bash
   ./scripts/build-rm.sh
   ```

   ```bash
   ./scripts/arm-smoke.py --build
   ```

   ```bash
   TABLET_HOST=10.11.99.1 ./scripts/deploy.sh
   ```

2. Close the app, then tap reload in AppLoad's app list or restart
   xochitl. Reopening the app alone keeps screens compiled from the old
   build (round 156).
3. Have a second Lichess account to hand (for chat and challenges), and an
   analysed game with many moves in the account's history.

## First open after an install (rounds 156–157)

4. Open the app. Home should come up as soon as the saved sign-in is
   checked, as fast as on later opens.
5. Wait about three seconds on Home, then open a game. The board should
   come up about as fast as on a second visit.
6. Count xochitl's cache files after a reboot and an app open, and again
   after a reload of AppLoad's list and an app open:

   ```bash
   find /home/root/.cache -name '*.qmlc' | wc -l
   ```

   - No files at all: xochitl keeps no cache and every boot compiles.
   - A count that holds across the reboot: boots reuse the cache.
   - About 77 more after the reload: the 2 MB set each reload leaves
     behind, which only AppLoad could stop.

## Screen, orientation and touch

7. Look for ghosting, slow refreshes and controls too small for a finger
   on every screen: sign-in, Home, New game, a live game, Review, History,
   Settings.
8. Paper Pro Move: the app opens in portrait.
9. Paper Pro with a keyboard folio: the landscape side-by-side layout
   fills the surface xochitl hands AppLoad (round 44).

## Double-tap guard (rounds 141–152)

Use a finger, not the pen. The answers decide how long the guard waits,
because only a tablet shows whether its scene graph reports frames.

10. On Home, double-tap Settings. Settings opens, and nothing on it takes
    the second tap: Sign out stays shut.
11. Tap History and, before it has drawn, tap where a card will be. No
    game opens.
    - If a game does open, the tablet reports no frames. The guard then
      keeps only the plain double-tap time and radius; step 10 is still
      caught. Note it: the handoff says what that means for the guard.
12. Once a screen has drawn, a second tap works as usual.
13. In Settings, tap Sign out, then quickly tap just above it and on it
    again. It stays armed, and nobody is signed out.
14. Leave the app alone after a tap. The window should go still within
    half a second: no refreshes at rest. If the panel keeps refreshing or
    the battery drains on an idle screen, a timer is being restarted by
    the frames it causes (round 151).

## Sleep during a wait (`RequestCooldown`'s sleep watch)

15. Get a button held for a Lichess wait (a 429's minute, say), put the
    tablet to sleep, and wake it after the wait has run out. The button
    should be free within two seconds of waking.

## Back to Home and Review (rounds 159–164)

16. From a game, go back to Home. The panel should change once, to Home
    with its games, ratings and any challenge, marked "Showing the last
    loaded games.". It changes once more when the read lands (the mark
    goes). It should never show "Loading your games…" first.
17. With many games, note how long Back takes to show Home. Then turn the
    page: its mini boards should be drawn in the same refresh as the page,
    not a moment after it.
18. Open Review on the longest analysed game in History. Note the time
    from the tap to the board and score sheet. The PC took about 0.25 ms a
    ply plus 35 ms (round 162). The sheet should appear with its clocks and
    judgment marks in the same refresh as the board.

## Fonts (rounds 155 and 234)

19. Have the second account send chat lines in Russian, Greek and
    Vietnamese, and "gg 👍". The first three should read in the app's own
    typeface. Emoji are not in the bundled font: they draw from the
    firmware's fonts if it has an emoji face, otherwise as boxes or
    nothing. Chinese, Japanese and Korean show as boxes unless a font is
    added under `/home/root/.local/share/fonts`.
20. List the firmware's fonts and how it hints them:

    ```bash
    fc-list
    ```

    ```bash
    fc-match -v Inter | grep -E 'hint|antialias'
    ```

    Without fontconfig's tools, read the files under `/etc/fonts/conf.d`.
    If the hinting is `hintfull`, look at Review's judged-move row and
    opening line, the first texts to be cut by a pixel or two there; round
    234 lists the widths and says how to measure them.

    If `fc-list` names a family Inter, the firmware has its own copy beside
    the app's subset of it, under the same name. On a Qt 6.7.3 host with
    Debian's full Inter, AppLoad's own text in that family lost two letters
    and Qt logged "distance-field glyph is not available with index ..."
    (round 300); the app's text drew right. Look for missing or wrong
    letters in the app, and for that line in `journalctl -u xochitl` while
    the app opens.

## Offers and the chat line (rounds 275–285)

21. In a live game, have the second account send "Shall we?" and offer a
    draw before its next move. The top status band should show "Draw
    offered" with Accept and Decline, and no chat line. Make a move
    without answering: the buttons go, and "Shall we?" should take their
    place cleanly, with no trace of the buttons left on the panel. It
    stays through the reply and goes when your next move lands.
22. Have it propose a takeback with a line, and accept. The line should
    show once the buttons go, after the position steps back.
23. With premoves on, have it send "Good luck", queue a premove while
    the line shows, then have it move and offer a draw with that move.
    The premove goes at once, and the band should be left with neither
    the offer nor the line, and no trace of either on the panel.
24. With premoves on, queue a premove and open Moves. Have the second
    account send "Good luck" and then move. The premove goes behind
    Moves; close Moves, and "Good luck" should still be on the band. It
    goes with your next move after that.

## Closing the app (rounds 306–316)

In the emulator, a tap on AppLoad's X unloads the app's screens and leaves
its backend running, still following the games; a press and hold ends
both. These steps check that the tablet's AppLoad does the same.

25. In a live game, tap X. Have the second account move and offer a draw,
    then reopen the app from AppLoad's list and open the game. The board
    should show the move, "Your move", and "Draw offered" with Accept and
    Decline.
26. Tap X again and have the second account send a chat line. The
    reopened board shows no line: a known gap that only the backend can
    close (round 313).
27. On New game, tap Find an opponent, then tap X. Reopened, Home lists
    no new game, and Lichess should pair nobody with the account. Then
    challenge the second account to a correspondence game, tap X and
    reopen: Home lists it under "Sent challenges" with Withdraw.
28. Press and hold X. The backend should end, so this prints nothing:

    ```bash
    pgrep -f backend/entry
    ```

    Reopened, the app is still signed in, with the same settings.

## Starting without Wi-Fi (round 318)

A start-up check that got no answer is tried again by itself while the
start-up screen shows (5 s, then 10, 20 and 40 s, then every minute). In
the emulator, a start with Lichess refusing connections showed the reason
at once and reached Home by itself once Lichess was back.

29. Turn Wi-Fi off, press and hold X, and open the app again. The start-up
    screen should read "Could not verify your saved Lichess sign-in. Check
    your connection and try again." with Try again and Sign in again. Turn
    Wi-Fi on and tap nothing: Home should open by itself within about a
    minute of the tablet being back online.
30. As Home opens by itself in step 29, tap New game at once and again a
    second later. The first tap, made within about a second of Home
    appearing, should do nothing; the second should open New game. A tap
    where Try again stood should never open a game.

## Boards that open by themselves (round 321)

A board that Lichess opens rather than a tap of yours (a seek paired, a
friend's accept, an arena's next pairing) takes no finger's or pen's tap
for its first second. In the test suite a tap where the result card's View
final board stood no longer opens the next arena game's Game actions; the
tablet's own touch timing is still to check.

31. Challenge the second account from New game. As it accepts and the
    board opens, tap where Cancel challenge stood, then tap one of your
    pawns a second later. The first tap should do nothing; the second
    should pick up the pawn.
32. Repeat step 31, but keep a finger on Cancel challenge as the board
    opens and lift it a second or two later. Nothing should happen: no
    Game actions, no piece picked up. The next tap on a pawn should pick
    it up.

## Offers in the top bar (rounds 341, 343 and 346)

An invitation that comes while another screen shows, or an arena or Swiss
game paired then, is offered in the top bar beside the screen's title, as
is an opponent's rematch offer once you leave its board. In the emulator
these offers showed and their taps opened Home or the board; how they look
on the panel, and Lichess's own timing, are still to check.

33. Open Settings and have the second account challenge you from the
    website. Within a few seconds the bar should show "New challenge ·
    View" beside "Settings", with "Settings" whole. Tap it: Home should
    open with the invitation first. Go back to Settings: nothing should
    be offered now.
34. On New game, tap Find an opponent and have the second account
    challenge you. Nothing should show in the bar while New game waits.
    Tap Cancel: "New challenge · View" should show.
35. Join a Lichess arena with both accounts. As your first game ends, tap
    Review game on the result card. When the arena pairs you again, the
    bar should show "Arena game started · Play"; tap it. The new game's
    board should open with its first-move countdown.
36. Play a game against the second account and finish it, then have the
    second account offer a rematch on the website. The result card's
    Rematch should turn into Accept rematch, with nothing in the bar. Tap
    Review game: the bar should show "New challenge · View". Tap it: Home
    should list the rematch. Open Settings: nothing should be offered. Back
    on Home, tap Accept: the rematch's board should open, sides swapped.
37. Repeat step 36 up to Review game, then have the second account take
    its offer back on the website. Note whether the bar's offer goes
    within a few seconds: lila seldom announces this (round 348). If it
    stays, tap it, then Accept on Home: Home should say "This rematch offer
    is no longer available."
