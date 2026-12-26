#if PERF
import QuartzCore
import SwiftData
import UIKit

/// Times everyday gestures on a journal as large as a real one after three years (the demo journal,
/// 30 days long, hides what grows with the history). Built only with the PERF condition, in Release:
///   -bench seed    fills an empty store, then quits
///   -bench launch  notes how long the launch took, then quits
///   -bench run     plays the whole scenario, then quits
///   -bench loop-…  repeats one gesture for three minutes, for tools/perf/profile.sh
/// Results go to Documents/bench.json; tools/perf/bench.sh compares two builds.
@MainActor
enum PerfBench {
    private static var mode: String? { DemoSupport.value(after: "-bench") }

    static func runIfAsked(_ appState: AppState, _ context: ModelContext) async {
        guard let mode else { return }
        if mode == "seed" {
            seed(context)
            exit(0)
        }
        if mode.hasPrefix("loop-") {
            await pause(2)
            await loop(String(mode.dropFirst(5)), appState, context)
            exit(0)
        }
        let monitor = MainThreadMonitor()
        await nextFrame()
        let results = Results()
        results["launch"] = Step(ms: millisecondsSinceProcessStart())
        await pause(1.2)
        results["launch, after the first frame"] = monitor.take()
        if mode == "run" { await scenario(appState, context, monitor, results) }
        let data = try? JSONEncoder().encode(results.steps)
        try? data?.write(to: URL.documentsDirectory.appending(path: "bench.json"))
        exit(0)
    }

    /// Milliseconds the main thread was busy: a block longer than a frame is a freeze one can feel.
    struct Step: Codable {
        /// Longest block, or the duration itself for a wait.
        var ms = 0.0
        var busy = 0.0
        /// Time beyond 1/60 s, summed over the blocks.
        var frozen = 0.0
    }

    private final class Results {
        private(set) var steps: [String: Step] = [:]
        subscript(name: String) -> Step? {
            get { steps[name] }
            set { steps[name] = newValue }
        }
    }

    // MARK: Scenario

    private static func scenario(_ appState: AppState, _ context: ModelContext, _ monitor: MainThreadMonitor,
                                 _ results: Results) async {
        func step(_ name: String, wait: Double = 0.45, _ action: () -> Void) async {
            _ = monitor.take()
            action()
            await pause(wait)
            results[name] = monitor.take()
        }
        func scroll(_ name: String) async {
            _ = monitor.take()
            await scrollThrough()
            results[name] = monitor.take()
        }

        for visit in ["first", "second"] {
            for (tab, name) in [(AppTab.today, "Journal"), (.program, "Programme"), (.profile, "Profil"), (.progress, "Accueil")] {
                await step("tab \(name), \(visit) visit") { appState.selectedTab = tab }
            }
        }
        await scroll("scroll Accueil")

        let foods = FoodDatabase.shared.search("yaourt", limit: 6).map(\.item)
        var ids: [UUID] = []
        for (index, food) in foods.enumerated() {
            await step("Accueil, log a food #\(index)") { ids.append(QuickLog.add(food, grams: 100, at: .now, in: context)) }
        }
        for (index, id) in ids.enumerated() {
            await step("Accueil, type a digit #\(index)") { QuickLog.setGrams(Double(110 + index), of: id, in: context) }
        }

        appState.selectedTab = .today
        await pause(0.5)
        for (index, id) in ids.enumerated() {
            await step("Journal, type a digit #\(index)") { QuickLog.setGrams(Double(130 + index), of: id, in: context) }
        }
        await scroll("scroll Journal")
        for index in 0..<6 {
            await step("Journal, previous day #\(index)") { appState.selectedDay = appState.selectedDay.adding(days: -1).startOfDay }
        }
        appState.selectedDay = appState.today

        for visit in 0..<2 {
            _ = monitor.take()
            let start = CACurrentMediaTime()
            appState.presentAdd(.search)
            while firstResponder() == nil, CACurrentMediaTime() - start < 5 { await nextFrame() }
            results["open the search until the keyboard #\(visit)"] = Step(ms: (CACurrentMediaTime() - start) * 1000)
            await pause(0.6)
            results["open the search #\(visit)"] = monitor.take()
            for (index, letter) in "poulet".enumerated() {
                await step("search, type a letter #\(visit)\(index)", wait: 0.3) { (firstResponder() as? UIKeyInput)?.insertText(String(letter)) }
            }
            await scroll("scroll the results #\(visit)")
            await step("close the search #\(visit)", wait: 0.6) { appState.addFlow = nil }
        }
        // What follows each save when the server sync is on. The report is built, then not sent: this
        // phone is paired with no server.
        for index in 0..<3 {
            _ = monitor.take()
            let nowhere = NutritionSync.Destination(url: URL(string: "https://127.0.0.1/api/nutrition/snapshot")!, token: "", archive: true)
            try? await NutritionSync.send(context, to: nowhere)
            _ = try? await NutritionSync.archive(context.container)
            await pause(0.3)
            results["server sync after a save #\(index)"] = monitor.take()
        }

        // Leaves the store as it was for the next run.
        QuickLog.delete(ids, in: context)
    }

    /// One second down, at the speed of a firm flick.
    private static func scrollThrough() async {
        guard let window = keyWindow, var view = window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.height * 0.42), with: nil) else { return }
        while !((view as? UIScrollView).map { $0.contentSize.height > $0.bounds.height + 50 } ?? false) {
            guard let next = view.superview else { return }
            view = next
        }
        guard let scroll = view as? UIScrollView else { return }
        let start = CACurrentMediaTime(), from = scroll.contentOffset.y
        while CACurrentMediaTime() - start < 1 {
            let end = max(from, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.contentOffset.y = min(end, from + (CACurrentMediaTime() - start) * 2400)
            await nextFrame()
        }
    }

    private static func loop(_ gesture: String, _ appState: AppState, _ context: ModelContext) async {
        let end = CACurrentMediaTime() + 180
        var turn = 0
        var logged: UUID?
        if gesture == "digit" || gesture == "journal" {
            appState.selectedTab = gesture == "digit" ? .progress : .today
            logged = FoodDatabase.shared.search("yaourt", limit: 1).first.map { QuickLog.add($0.item, grams: 100, at: .now, in: context) }
        }
        if gesture == "letters" {
            appState.presentAdd(.search)
            await pause(2)
        }
        while CACurrentMediaTime() < end {
            turn += 1
            switch gesture {
            case "digit", "journal":
                if let logged { QuickLog.setGrams(Double(100 + turn % 50), of: logged, in: context) }
                await pause(0.05)
            case "search":
                appState.presentAdd(.search)
                await pause(0.8)
                appState.addFlow = nil
                await pause(0.4)
            case "days":
                if turn == 1 { appState.selectedTab = .today }
                appState.selectedDay = appState.today.adding(days: -(turn % 20)).startOfDay
                await pause(0.3)
            case "letters":
                let input = firstResponder() as? UIKeyInput
                if turn % 12 < 6 { input?.insertText(String(Array("poulet")[turn % 12])) } else { input?.deleteBackward() }
                await pause(0.12)
            default:
                appState.selectedTab = [.today, .program, .profile, .progress][turn % 4]
                await pause(0.3)
            }
        }
        if let logged { QuickLog.delete([logged], in: context) }
    }

    // MARK: Data

    /// 1,200 weigh-ins, 1,120 days from Apple Health, ten foods a day for the last 33 days.
    private static func seed(_ context: ModelContext) {
        let today = Date.now.startOfDay
        let profile = UserProfile.current(in: context)
        profile.hasCompletedOnboarding = true
        profile.goal = .gain
        profile.targetWeightKg = 80
        profile.calorieTarget = 2600
        profile.lastCheckInDate = today
        for offset in 0..<1200 {
            let day = today.adding(days: -offset)
            context.insert(WeightEntry(date: day.addingTimeInterval(7 * 3600), kg: 75 + sin(Double(offset) / 40) * 3))
            if offset >= 33, offset < 1153 { context.insert(HealthDay(day: day, kcal: 2400 + Double(offset * 37 % 600))) }
        }
        let foods = ["poulet", "riz", "oeuf", "banane", "pain", "skyr", "saumon", "avoine", "pomme", "fromage"]
            .flatMap { FoodDatabase.shared.search($0, limit: 8).map(\.item) }
        // Without foods the journal stays empty and every number is worthless.
        guard foods.count >= 40 else { exit(1) }
        for offset in 0..<33 {
            let day = today.adding(days: -offset)
            for (index, hour) in [7, 7, 8, 10, 12, 12, 13, 16, 20, 20].enumerated() where !foods.isEmpty {
                context.insert(JournalEntry(item: foods[(offset * 3 + index * 7) % foods.count], grams: Double(80 + index * 15), day: day,
                                            meal: .suggested(for: day.addingTimeInterval(Double(hour) * 3600)),
                                            at: day.addingTimeInterval(Double(hour) * 3600 + Double(index) * 60)))
            }
        }
        for weeks in 1...4 {
            let checkIn = CoachingCheckIn(date: today.adding(days: -7 * weeks), kindRaw: "weekly")
            checkIn.calorieTarget = 2500
            context.insert(checkIn)
        }
        var plan = AssiettePlan()
        plan.carrySince = EngineDayKey.string(today.adding(days: -33))
        PlanStore.shared.plan = plan
        for day in 1...7 { WeekdayCalorieTargets.set(2500 + day * 20, forISOWeekday: day) }
        try? context.save()
        UserDefaults.standard.synchronize()
        let entries = (try? context.fetchCount(FetchDescriptor<JournalEntry>())) ?? 0
        try? "{\"entries\": \(entries)}".write(to: URL.documentsDirectory.appending(path: "bench.json"), atomically: true, encoding: .utf8)
    }

    // MARK: Tools

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private static func firstResponder() -> UIResponder? {
        func find(_ view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        return keyWindow.flatMap(find)
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func nextFrame() async {
        await withCheckedContinuation { continuation in FrameWaiter { continuation.resume() }.start() }
    }

    private static func millisecondsSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        return (Date.now.timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6) * 1000
    }
}

private final class FrameWaiter: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }

    func start() { CADisplayLink(target: self, selector: #selector(tick)).add(to: .main, forMode: .common) }

    @objc private func tick(_ link: CADisplayLink) {
        link.invalidate()
        action()
    }
}

/// Length of each stretch of work of the main run loop, layout and drawing included.
private final class MainThreadMonitor {
    private var wokeAt = CACurrentMediaTime()
    private var step = PerfBench.Step()

    init() {
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { [self] _, _ in
            wokeAt = CACurrentMediaTime()
        }
        // Last of all, hence after the Core Animation commit.
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [self] _, _ in
            note()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
    }

    private func note() {
        let ms = (CACurrentMediaTime() - wokeAt) * 1000
        step.ms = max(step.ms, ms)
        step.busy += ms
        step.frozen += max(0, ms - 1000 / 60)
        wokeAt = CACurrentMediaTime()
    }

    func take() -> PerfBench.Step {
        defer { step = .init() }
        return step
    }
}
#endif
