import Foundation

@main
struct CourseTest {
    static func main() {
        let suite = "Test.route.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        var book = CourseBook(store: store)
        let presets = CustomCourse.featured.map(\.route)
        precondition(presets.count == 6)
        for bad in ["", "??", "ND2-", "ND2-D1E1", "ND1-C3C4", "ND1-D1D2", "ND1-D2E3",
                    "ND1-D3D3", "ND1-D2X2", "ND1-D2A0", "ND1-D2B2B4D4E4", "ND1-D2F", "ND1-💥"] {
            precondition(CustomCourse(code: bad) == nil, bad)
        }
        var draft = CustomCourse()
        book.draft = draft
        precondition(CourseBook(store: store).draft == draft)
        precondition(draft.add(10))
        book.draft = draft
        precondition(CourseBook(store: store).draft == draft)
        draft.undo()
        precondition(draft.gates.isEmpty)
        precondition(!draft.add(-1) && !draft.add(49))
        precondition(draft.add(10) && draft.add(12) && draft.add(26) && draft.add(24))
        draft.setLaps(2)
        precondition(draft == presets[1] && draft.meters == 2435 && draft.count == 8)
        book.draft = draft
        precondition(CourseBook(store: store).draft == draft)
        draft.undo()
        precondition(draft.laps == 1 && draft.gates.count == 3 && !draft.closed)
        let courses = (1...162).map { CustomCourse.daily($0) }
        precondition(Set(courses.map(\.code)).count == courses.count)
        for item in courses { precondition(item.closed && item.count == 6) }
        for item in courses + presets {
            precondition(item.ready && item.seconds < 500 && item.meters <= CustomCourse.maxLength + 35)
            precondition(CustomCourse(code: " " + item.code.lowercased() + "\n") == item)
            var from = StreetPoint(0, 35)
            var meters = 0
            for i in 0..<item.count {
                let p = CustomCourse.point(item.gates[i % item.gates.count])
                precondition((from.x == p.x || from.z == p.z) && p != from)
                meters += Int(from.distance(p))
                from = p
            }
            precondition(meters == item.meters)
        }
        for i in courses.indices {
            let day = i + 1
            let item = courses[i]
            let splits = (1...item.count).map { Double($0 * 4) }
            book.pin(item)
            book.pin(item)
            precondition(book.finish(item, splits: [1000], day: day) == 0)
            precondition(book.finish(item, splits: splits, day: day) == 1200)
            book = CourseBook(store: store)
            precondition(book.finish(item, splits: splits.map { $0 + 1 }, day: day) == 0)
            var tied = splits
            tied[0] -= 1
            precondition(book.finish(item, splits: tied, day: day) == 0)
            precondition(book.best(item)?.splits == splits)
        }
        precondition(book.times.count == 36 && book.pins.count == CourseBook.capacity)
        for pin in book.pins { precondition(book.best(pin) != nil) }
        book.remove(courses[0])
        precondition(!CourseBook(store: store).pins.contains(courses[0]))
        print("PASS: 6 featured and 162 daily courses, lap lengths, imports, drafts, saves and daily rewards")
    }
}
