// Pen taps through the app, as the tablet's pen makes them. A test tool
// for rounds 143 and 325: QtTest makes mouse and touch events but no
// tablet events, so this feeds them in through
// QWindowSystemInterface::handleTabletEvent, the path a tablet driver
// takes. With the platform not making mouse events itself (as on the
// tablet's evdev platform), Qt turns a pen event nothing accepted into a
// mouse event.
//
// Build against the system Qt 6 (it declares the two private calls it
// needs, so no private headers are required):
//   g++ -std=c++17 -fPIC -o /tmp/pen-probe scripts/pen-probe.cpp
//       $(pkg-config --cflags --libs Qt6Quick Qt6Qml Qt6Gui)
// (one command line).
// Run from the repository's root:
//   QT_QPA_PLATFORM=offscreen /tmp/pen-probe home
//   QT_QPA_PLATFORM=offscreen /tmp/pen-probe unasked
//
// home (round 143): a pen double tap on Home's Settings opens Settings
// once and leaves Dark mode alone; a pen tap later flips it.
// unasked (round 325): a board Lichess opens by itself takes no pen tap
// for its first second, nor a pen held down through it and lifted after;
// a pen tap after it picks up the pawn. Add "nohold" to stop the hold and
// see the same first tap pick the pawn up.
#include <QDir>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QPointingDevice>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickView>
#include <QThread>
#include <QDebug>

class QWindowSystemInterface {
public:
    static bool handleTabletEvent(QWindow *window, ulong timestamp, const QPointingDevice *device,
                                  const QPointF &local, const QPointF &global,
                                  Qt::MouseButtons buttons, qreal pressure, int xTilt, int yTilt,
                                  qreal tangentialPressure, qreal rotation, int z,
                                  Qt::KeyboardModifiers modifiers);
    static void registerInputDevice(const QInputDevice *device);
    static bool flushWindowSystemEvents(QEventLoop::ProcessEventsFlags flags);
};

class QWindowSystemInterfacePrivate {
public:
    class TabletEvent { public: static void setPlatformSynthesizesMouse(bool v); };
};

// The scene: the app in a Loader, and what the scenarios ask of it. Its
// test endpoint stands in for the backend, as in the QML test suite.
static const char *scene = R"QML(
import QtQuick

Item {
    id: root
    width: 954; height: 1696
    Loader { id: loader; anchors.fill: parent; source: "frontend/ui/main.qml" }
    readonly property var app: loader.item
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    property var cache: ({})
    function find(item, name) {
        if (!item) return null
        if (item.objectName === name && item.visible) return item
        for (var i = 0; i < item.children.length; i++) { var hit = find(item.children[i], name); if (hit) return hit }
        return null
    }
    function findAny(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        if (item.children)
            for (var i = 0; i < item.children.length; i++) { var hit = findAny(item.children[i], name); if (hit) return hit }
        if (item.resources)
            for (var j = 0; j < item.resources.length; j++) { var h = findAny(item.resources[j], name); if (h) return h }
        return null
    }
    function named(name) {
        if (!cache[name]) cache[name] = findAny(app, name)
        return cache[name]
    }
    function ep() { return named("testAppLoadEndpoint") }
    function screen() { return find(app, "screenLoader") }
    function sent(type) { return ep().sentMessages.filter(function(m) { return m.type === type }) }
    function centreOf(item) { return item.mapToItem(root, item.width / 2, item.height / 2) }

    function setupHome() {
        ep().reply({type: "TokenVerified", username: "player"})
        var reads = sent("RequestHome")
        ep().reply({type: "HomeState", request_id: reads[reads.length - 1].request_id, wifi_connected: true, ongoing_games: []})
        ep().reply({type: "PendingChallenges", challenges: [], outgoing: []})
    }
    function settingsPoint() { return centreOf(find(app, "homeSettings")) }
    function homeState() {
        return "screen " + String(screen().source).split("/").pop() + " darkMode " + app.darkMode +
            " saves " + sent("SaveSettings").length + " swallowed " + named("doubleTapGuard").swallowedCount
    }

    function setupWaiting() {
        ep().reply({type: "TokenVerified", username: "player"})
        app.navigateTo("SeekScreen.qml")
        var seek = screen().item
        seek.submitSeek()
        ep().reply({type: "SeekCreated", request_id: seek.matchRequestId})
    }
    function pairNow(noHold) {
        ep().reply({type: "GameStarted", game_id: "paired", from_realtime_lobby: true, board_supported: true})
        var moves = []
        var files = "abcdefgh"
        for (var f = 0; f < 8; ++f)
            moves.push({from: files[f] + "2", to: files[f] + "3"}, {from: files[f] + "2", to: files[f] + "4"})
        ep().reply({type: "BoardState", game_id: "paired", fen: startFen, turn: "white", your_color: "white",
                    white_time_ms: 180000, black_time_ms: 180000, legal_moves: moves,
                    position_history: [startFen], move_history: [],
                    opponent_player: {id: "rival", name: "Rival"}, can_abort: true})
        if (noHold) named("unaskedBoardTimer").stop()
    }
    function squarePoint(name) { return centreOf(find(screen().item, "boardSquare-" + name)) }
    function held() { return named("unaskedBoardTimer").running }
    function boardState() {
        var item = screen().item
        return "screen " + String(screen().source).split("/").pop() + " selected '" + item.selectedSquare +
            "' held " + held() + " swallowed " + named("doubleTapGuard").swallowedCount
    }
}
)QML";

static QElapsedTimer eventClock;
static QQuickView *view = nullptr;
static const QPointingDevice *pen = nullptr;

static void pump(int ms) {
    QElapsedTimer t;
    t.start();
    while (t.elapsed() < ms) {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 5);
        QThread::msleep(1);
    }
}

static void penAt(QPointF p, bool down) {
    QWindowSystemInterface::handleTabletEvent(view, ulong(eventClock.elapsed()), pen, p, view->mapToGlobal(p),
        down ? Qt::LeftButton : Qt::NoButton, down ? 0.5 : 0.0, 0, 0, 0, 0, 0, Qt::NoModifier);
    QWindowSystemInterface::flushWindowSystemEvents(QEventLoop::AllEvents);
}

static void penTap(QPointF p) {
    penAt(p, true);
    pump(40);
    penAt(p, false);
}

static QVariant call(const char *name, const QVariant &arg = QVariant()) {
    QVariant result;
    if (arg.isValid())
        QMetaObject::invokeMethod(view->rootObject(), name, Q_RETURN_ARG(QVariant, result), Q_ARG(QVariant, arg));
    else
        QMetaObject::invokeMethod(view->rootObject(), name, Q_RETURN_ARG(QVariant, result));
    return result;
}

static void home() {
    call("setupHome");
    pump(1500);
    QPointF s = call("settingsPoint").toPointF();
    qInfo().noquote() << "HOME start" << call("homeState").toString();
    penTap(s);
    pump(100);
    penTap(QPointF(s.x() + 20, s.y()));
    pump(100);
    qInfo().noquote() << "HOME pen double tap" << call("homeState").toString();
    pump(700);
    penTap(s);
    pump(200);
    qInfo().noquote() << "HOME pen tap later" << call("homeState").toString();
}

static void unasked(bool noHold) {
    call("setupWaiting");
    pump(500);
    QElapsedTimer opened;
    opened.start();
    call("pairNow", noHold);
    pump(150);
    QPointF e2 = call("squarePoint", QString("e2")).toPointF();
    qInfo().noquote() << "UNASKED opened" << call("boardState").toString();
    penTap(e2);
    pump(60);
    qInfo().noquote() << "UNASKED pen tap at" << opened.elapsed() << "ms" << call("boardState").toString();
    // Down in the moment, lifted once it is over.
    penAt(e2, true);
    while (call("held").toBool() && opened.elapsed() < 5000) pump(10);
    pump(100);
    penAt(e2, false);
    pump(60);
    qInfo().noquote() << "UNASKED pen held past it, lifted at" << opened.elapsed() << "ms"
                      << call("boardState").toString();
    pump(500);
    penTap(e2);
    pump(100);
    qInfo().noquote() << "UNASKED pen tap at" << opened.elapsed() << "ms" << call("boardState").toString();
}

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    const QStringList args = app.arguments();
    const QString scenario = args.value(1);
    if (scenario != "home" && scenario != "unasked") {
        qWarning() << "usage: pen-probe home | unasked [nohold]  (run from the repository's root)";
        return 2;
    }
    // As on the tablet's evdev platform: Qt itself makes the mouse event
    // from a pen event nothing accepted.
    QWindowSystemInterfacePrivate::TabletEvent::setPlatformSynthesizesMouse(false);
    eventClock.start();
    QQuickView window;
    view = &window;
    window.engine()->addImportPath(QDir::current().filePath("frontend/tests/imports"));
    QQmlComponent component(window.engine());
    component.setData(scene, QUrl::fromLocalFile(QDir::current().filePath("pen-probe.qml")));
    QObject *root = component.create();
    if (!root) {
        qWarning() << component.errors();
        return 2;
    }
    window.setContent(component.url(), &component, root);
    window.resize(954, 1696);
    window.show();
    pump(300);
    auto *device = new QPointingDevice("probe pen", 4711, QInputDevice::DeviceType::Stylus,
        QPointingDevice::PointerType::Pen,
        QInputDevice::Capability::Position | QInputDevice::Capability::Pressure, 1, 3);
    QWindowSystemInterface::registerInputDevice(device);
    pen = device;
    if (scenario == "home") home();
    else unasked(args.contains("nohold"));
    return 0;
}
