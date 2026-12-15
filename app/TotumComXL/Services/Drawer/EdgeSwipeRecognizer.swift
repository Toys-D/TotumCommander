import Foundation

/// Палец на трекпаде: x и y от 0 до 1, x — слева направо, y — снизу вверх.
struct TouchPoint: Equatable, Sendable {
    var id: Int32
    var x: Float
    var y: Float
}

/// Жесты у левого края трекпада: «два пальца с корпуса на трекпад, слева направо» и обратный —
/// «два пальца справа налево и дальше, за край».
///
/// Касания идут от первого пальца до отрыва всех. Если первый палец сел у самого левого края,
/// значит, пальцы въехали с корпуса: обычное смахивание так не начинается, его начало всегда
/// внутри. Пока такие пальцы на трекпаде, прокрутку и смахивания программам не отдаём, иначе
/// браузер от того же движения ушёл бы назад. Три пальца и больше — жесты системы, их не держим.
///
/// Обратный жест узнаётся, когда пальцы оторвались: последнее, где их видел трекпад, — у самого
/// края. Обычное смахивание влево кончается внутри. Пока пальцы едут, программы получают всё как
/// обычно: заранее не узнать, уйдут ли пальцы за край.
///
/// Только расчёт, без трекпада и событий: проверяется на записанных касаниях.
struct EdgeSwipeRecognizer: Sendable {
    enum Gesture: Equatable, Sendable {
        /// С корпуса на трекпад, слева направо.
        case edgeIn
        /// Справа налево и за левый край.
        case edgeOut
    }

    /// У края — левее этого. С корпуса пальцы садятся на 0,000–0,006, обычные смахивания
    /// начинаются от 0,12.
    static let edgeZone: Float = 0.05
    /// Столько ведущий палец должен проехать вправо: десятая часть ширины трекпада.
    static let distance: Float = 0.10
    /// Столько ведущий палец должен проехать влево, уходя за край.
    static let exitDistance: Float = 0.10
    /// Уходящий за край палец трекпад теряет чуть раньше края; обычное смахивание влево
    /// кончается куда дальше.
    static let exitZone: Float = 0.08
    /// Второй палец жеста садится вслед за первым. Позже — это уже другое: вели курсор одним
    /// пальцем от края, а потом поставили второй, чтобы прокрутить.
    static let secondFingerDelay: TimeInterval = 0.25
    /// Сколько после отрыва пальцев ещё держать события — хвост инерции прокрутки.
    static let momentumTail: TimeInterval = 0.5

    /// Палец касается трекпада, а не висит над ним и не отрывается.
    static func isTouching(state: Int32) -> Bool { (3...5).contains(state) }

    private struct Session: Sendable {
        var began: TimeInterval
        var fromEdge: Bool
        /// Второй палец сел слишком поздно — это не жест, что бы ни было дальше.
        var notGesture = false
        var maxFingers: Int
        /// Где каждый палец был, когда его заметили.
        var start: [Int32: TouchPoint]
        /// Где каждый палец был в последний раз — для обратного жеста.
        var last: [Int32: TouchPoint] = [:]
        var fired = false
    }

    private var session: Session?
    private var tailUntil: TimeInterval = 0

    /// Очередной кадр касаний. Узнанный сейчас жест — каждый не больше раза за касание.
    mutating func feed(_ touches: [TouchPoint], at time: TimeInterval) -> Gesture? {
        guard !touches.isEmpty else {
            defer { session = nil }
            guard let ended = session else { return nil }
            if ended.fromEdge, !ended.notGesture, ended.maxFingers <= 2 {
                tailUntil = time + Self.momentumTail
            }
            guard Self.wentOut(ended) else { return nil }
            // Хвост инерции после жеста программам тоже не нужен.
            tailUntil = time + Self.momentumTail
            return .edgeOut
        }
        if session == nil {
            session = Session(began: time, fromEdge: false, maxFingers: 0, start: [:])
            // Новое касание — новое решение: хвост прошлого жеста ему не мешает.
            tailUntil = 0
        }
        guard var current = session else { return nil }
        if current.maxFingers == 1, touches.count >= 2, time - current.began > Self.secondFingerDelay {
            current.notGesture = true
        }
        current.maxFingers = max(current.maxFingers, touches.count)
        for touch in touches {
            if current.start[touch.id] == nil {
                current.start[touch.id] = touch
                // Пришёл с корпуса: сел у самого края. Пальцы друг за другом садятся по
                // очереди, и ведущий, если ехал быстро, трекпад может заметить чуть дальше края —
                // тогда с корпуса пришёл второй.
                if touch.x <= Self.edgeZone, current.maxFingers <= 2,
                   time - current.began <= Self.secondFingerDelay { current.fromEdge = true }
            }
            current.last[touch.id] = touch
        }
        var fired: Gesture?
        if !current.fired, current.fromEdge, !current.notGesture, current.maxFingers == 2, touches.count == 2 {
            let moves = touches.compactMap { touch in
                current.start[touch.id].map { (dx: touch.x - $0.x, dy: touch.y - $0.y) }
            }
            // Решает ведущий палец: второй, если шли друг за другом, сел позже и проехал меньше.
            // Он только не должен ехать назад — так бывает в щипке и повороте.
            if let lead = moves.max(by: { $0.dx < $1.dx }), let other = moves.map(\.dx).min(),
               lead.dx >= Self.distance, lead.dx > 2 * abs(lead.dy), other >= -0.02 {
                current.fired = true
                fired = .edgeIn
            }
        }
        session = current
        return fired
    }

    /// Два пальца проехали влево и последний раз были у самого края. Решает ведущий палец —
    /// левый; рука ведёт пальцы дугой, поэтому вбок достаточно чуть больше, чем вверх или вниз.
    private static func wentOut(_ session: Session) -> Bool {
        guard !session.fromEdge, !session.notGesture, session.maxFingers == 2 else { return false }
        let moves = session.last.compactMap { id, last in
            session.start[id].map { (dx: last.x - $0.x, dy: last.y - $0.y, x: last.x) }
        }
        guard moves.count >= 2, let lead = moves.min(by: { $0.dx < $1.dx }),
              let other = moves.map(\.dx).max(), let leftmost = moves.map(\.x).min() else { return false }
        return lead.dx <= -exitDistance && -lead.dx > 1.5 * abs(lead.dy) && other <= 0.02 && leftmost <= exitZone
    }

    /// Не отдавать ли сейчас программам прокрутку и смахивания.
    func blocksEvents(at time: TimeInterval) -> Bool {
        if let session { return session.fromEdge && !session.notGesture && session.maxFingers <= 2 }
        return time < tailUntil
    }
}
