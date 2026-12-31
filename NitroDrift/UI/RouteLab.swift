import SwiftUI

extension NitroTheme {
    static let lilac = Color(red: 0.74, green: 0.61, blue: 1)
}

struct RouteLab: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var draft: CustomCourse?
    @State private var day = CustomCourse.day()
    @State private var saved = false
    @State private var importing = false
    @State private var entered = ""
    @State private var error = false
    @State private var hint = ""
    @State private var rivals = false
    @State private var removePin = false
    private var daily: CustomCourse { CustomCourse.daily(day) }
    private var course: CustomCourse { draft ?? daily }
    private var isSaved: Bool { session.courseBook.pins.contains(course) }
    private var hasBonus: Bool { course == daily && session.courseBook.lastBonus < day }
    private var name: String { course == daily ? "Daily Run" : course.label }
    private let tint = NitroTheme.lilac

    private func select(_ next: CustomCourse) {
        draft = next
        session.courseBook.draft = next
        hint = ""
        session.feedback(.light)
    }

    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.height < 355 || geo.size.width < 670
            let pad: CGFloat = tight ? 9 : 16
            let content = geo.size.width - 4 * pad
            let mapSide = min(geo.size.height - (tight ? 82 : 97), content * 0.42)
            let rail = (content - mapSide) / 2
            VStack(spacing: tight ? 6 : 10) {
                header(tight)
                HStack(alignment: .top, spacing: pad) {
                    picks(tight).frame(width: rail)
                    VStack(spacing: 5) {
                        CourseGrid(course: course) { id in
                            var newCourse = course
                            if newCourse.add(id) { select(newCourse) }
                            else { hint = course.closed ? "Undo or start a new route" : "Tap a glowing junction" }
                        }
                        .frame(width: mapSide, height: mapSide)
                        Text(instruction)
                            .font(.system(size: tight ? 10 : 12, weight: .bold, design: .rounded))
                            .foregroundStyle(hint.isEmpty ? .white.opacity(0.83) : NitroTheme.gold)
                    }.frame(width: mapSide)
                    details(tight).frame(width: rail)
                }
            }
            .padding(.vertical, tight ? 6 : 11).padding(.horizontal, pad)
            .background(NitroTheme.background.opacity(0.94).ignoresSafeArea())
            .lineLimit(1).minimumScaleFactor(0.68)
            .font(.system(size: tight ? 11 : 13, weight: .heavy, design: .rounded))
            .buttonStyle(NitroPressStyle())
        }
        .onAppear { draft = session.courseBook.draft }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            day = CustomCourse.day()
        }
        .alert("Enter route code", isPresented: $importing) {
            TextField("ND2-D2F2F4D4", text: $entered)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Load") {
                if let next = CustomCourse(code: entered), next.ready { select(next) }
                else { error = true }
            }
        } message: { Text("Paste a code shared from Route Lab.") }
        .alert("Invalid route", isPresented: $error) {
            Button("OK") {}
        } message: { Text("Check the code and try again. Your route is unchanged.") }
        .alert("Remove saved route?", isPresented: $removePin) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { session.courseBook.remove(course) }
        } message: { Text("The current route will stay on the map.") }
    }

    private var instruction: String {
        if !hint.isEmpty { return hint }
        if course.closed { return "Loop closed  •  Tap New to build a route" }
        if !(0..<49).contains(where: course.allows) { return "Route full  •  Undo to edit" }
        if course.gates.isEmpty { return "Tap a glowing junction to start" }
        return course.allows(CustomCourse.start) ? "Tap S to close the loop" : "Tap a lit dot to add a gate"
    }

    private func header(_ tight: Bool) -> some View {
        HStack(spacing: tight ? 6 : 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.headline.bold()).frame(width: 42, height: 42)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }.accessibilityLabel("Back to events")
            Text("ROUTE LAB").font(.system(size: tight ? 21 : 26, weight: .black)).italic().fontWidth(.condensed)
            Spacer(minLength: 2)
            tool("Undo", "arrow.uturn.backward") {
                var undo = course
                undo.undo()
                select(undo)
            }.disabled(course.gates.isEmpty).opacity(course.gates.isEmpty ? 0.4 : 1)
            tool("New", "plus") { select(CustomCourse()) }
            tool("Enter code", "square.and.arrow.down") { entered = ""; importing = true }
        }.frame(height: 42)
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).padding(.horizontal, 12).frame(height: 40)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private func picks(_ tight: Bool) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 3) {
                ForEach([false, true], id: \.self) { pins in
                    Button { saved = pins } label: {
                        Text(pins ? "Saved  \(session.courseBook.pins.count)" : "Featured")
                            .frame(maxWidth: .infinity, minHeight: tight ? 32 : 37)
                            .foregroundStyle(saved == pins ? NitroTheme.background : .white)
                            .background(saved == pins ? tint : .clear, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }.padding(3).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            ScrollView {
                VStack(spacing: 6) {
                    if saved {
                        ForEach(session.courseBook.pins) { pin in row(pin.label, pin, tight) }
                        if session.courseBook.pins.isEmpty {
                            Label("Save up to 12 routes", systemImage: "bookmark")
                                .foregroundStyle(.white.opacity(0.7)).padding(.vertical, 20)
                        }
                    } else {
                        row("Daily Run", daily, tight, today: true)
                        ForEach(CustomCourse.featured.indices, id: \.self) { i in
                            let item = CustomCourse.featured[i]
                            row(item.name, item.route, tight)
                        }
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private func row(_ title: String, _ route: CustomCourse, _ tight: Bool, today: Bool = false) -> some View {
        let active = course == route
        let color = today ? NitroTheme.gold : tint
        return Button { select(route) } label: {
            HStack(spacing: 10) {
                Image(systemName: today ? "sunrise.fill" : route.closed ? "arrow.triangle.2.circlepath" : "flag.checkered")
                    .foregroundStyle(color).frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: tight ? 13 : 15, weight: .heavy, design: .rounded))
                    Text(today ? (session.courseBook.lastBonus < day ? "+1,200 CR BONUS" : "BONUS CLAIMED")
                         : saved ? route.code : "\(route.meters) M  •  \(route.count) GATES")
                        .foregroundStyle(today ? color : .white.opacity(0.7))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(color) }
            }
            .padding(.horizontal, tight ? 8 : 12).frame(height: tight ? 48 : 57)
            .background(active ? color.opacity(0.14) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(active ? color : .white.opacity(0.08)) }
        }
    }

    private func details(_ tight: Bool) -> some View {
        let best = session.courseBook.best(course)
        return VStack(alignment: .leading, spacing: tight ? 5 : 8) {
            Text(course.gates.isEmpty ? "NEW ROUTE" : name.uppercased())
                .font(.system(size: tight ? 21 : 26, weight: .black)).fontWidth(.condensed).italic()
            HStack {
                Label("\(course.gates.isEmpty ? 0 : course.meters) m", systemImage: "road.lanes")
                Spacer()
                Label("\(course.seconds) s", systemImage: "stopwatch.fill")
            }.foregroundStyle(tint)
            HStack {
                Text("Laps")
                Spacer(minLength: 4)
                ForEach(1...3, id: \.self) { n in
                    Button {
                        var variant = course
                        variant.setLaps(n)
                        select(variant)
                    } label: {
                        Text("\(n)").frame(maxWidth: 42, minHeight: tight ? 30 : 36)
                            .foregroundStyle(n == course.laps ? NitroTheme.background : .white)
                            .background(n == course.laps ? tint : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    }.disabled(n > course.maxLaps).opacity(n > course.maxLaps ? 0.32 : 1)
                }
            }
            if course.ready {
                HStack {
                    Text("\((course.prize + (hasBonus ? 1200 : 0)).formatted()) CR").foregroundStyle(NitroTheme.gold)
                    Spacer(minLength: 4)
                    if let best { Text(String(format: "PB %.2fs", best.total)).monospacedDigit() }
                    else { Text("\(course.count) gates").opacity(0.76) }
                }
            } else {
                Text("Place 2–10 gates. Return to S for laps.").lineLimit(2).foregroundStyle(.white.opacity(0.78))
            }
            Spacer(minLength: 0)
            if course.ready {
                ShareLink(item: course.code) {
                    HStack(spacing: 6) {
                        Text(course.code).font(.system(size: tight ? 11 : 13, weight: .bold, design: .monospaced))
                        Spacer(minLength: 1)
                        Image(systemName: "square.and.arrow.up")
                    }.frame(height: tight ? 27 : 34).foregroundStyle(tint)
                }.accessibilityLabel("Share route code \(course.code)")
                Button {
                    if isSaved { removePin = true }
                    else if session.courseBook.pins.count == CourseBook.capacity { hint = "Remove a saved route to make room" }
                    else { session.courseBook.pin(course); hint = "" }
                } label: {
                    Label(isSaved ? "Saved" : "Save route", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                        .frame(maxWidth: .infinity, minHeight: tight ? 34 : 40)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                }
            }
            HStack(spacing: 6) {
                Button { session.runCourse(course) } label: {
                    Text("TIME TRIAL").frame(maxWidth: .infinity, minHeight: tight ? 42 : 50)
                        .foregroundStyle(NitroTheme.background)
                        .background(tint, in: RoundedRectangle(cornerRadius: 11))
                }
                Button { rivals = true } label: {
                    Text("RIVALS").frame(maxWidth: .infinity, minHeight: tight ? 42 : 50)
                        .foregroundStyle(NitroTheme.gold)
                        .background(NitroTheme.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 11))
                        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(NitroTheme.gold.opacity(0.65)) }
                }
                .confirmationDialog("Race three rivals", isPresented: $rivals, titleVisibility: .visible) {
                    ForEach(GPClass.allCases, id: \.rawValue) { tier in
                        Button("\(tier.title) · \(tier.scale(course.prize)) CR for 1st") {
                            session.raceRivals(course, tier: tier)
                        }
                    }
                } message: { Text("Non-contact race. Personal bests and daily bonuses stay in Time Trial.") }
            }.font(.system(size: tight ? 14 : 16, weight: .black)).fontWidth(.condensed).italic()
                .disabled(!course.ready).opacity(course.ready ? 1 : 0.4)
        }
    }
}

struct CourseGrid: View {
    let course: CustomCourse
    let onTap: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            let cell = geo.size.width / 7
            Canvas { context, size in
                let origin = CGPoint(x: size.width / 2, y: size.height / 2)
                func point(_ index: Int) -> CGPoint {
                    CGPoint(x: (CGFloat(index % 7) + 0.5) * cell, y: (CGFloat(index / 7) + 0.5) * cell)
                }
                var blocks = context
                blocks.translateBy(x: origin.x, y: origin.y)
                blocks.scaleBy(x: cell / 150, y: cell / 150)
                blocks.fill(MiniMapView.lots, with: .color(.white.opacity(0.08)))
                blocks.fill(MiniMapView.roofs, with: .color(.white.opacity(0.075)))
                var roads = Path()
                for i in 0..<7 {
                    roads.move(to: point(i))
                    roads.addLine(to: point(i + 42))
                    roads.move(to: point(i * 7))
                    roads.addLine(to: point(i * 7 + 6))
                }
                context.stroke(roads, with: .color(.white.opacity(0.19)), lineWidth: 3)
                Self.draw(course, in: &context, point: point, scale: cell, editing: true, passed: 0)
            }
            .background(NitroTheme.lilac.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)) }
            .contentShape(Rectangle())
            .onTapGesture { p in
                let i = max(0, min(6, Int(p.x / cell)))
                let j = max(0, min(6, Int(p.y / cell)))
                onTap(j * 7 + i)
            }
            .accessibilityRepresentation {
                ForEach((0..<49).filter { course.allows($0) }, id: \.self) { id in
                    Button("Add junction " + CustomCourse.grid(id)) { onTap(id) }
                }
            }
        }
    }

    static func draw(_ course: CustomCourse, in ctx: inout GraphicsContext, point: (Int) -> CGPoint,
                     scale: CGFloat, editing: Bool, passed: Int) {
        let color = NitroTheme.lilac
        let sequence = [CustomCourse.start] + course.gates
        var line = Path()
        line.addLines(sequence.map(point))
        ctx.stroke(line, with: .color(color.opacity(0.22)), style: StrokeStyle(lineWidth: 10, lineJoin: .round))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
        for i in 0..<49 {
            let p = point(i)
            let gate = course.gates.firstIndex(of: i)
            let start = i == CustomCourse.start
            let valid = editing && course.allows(i)
            let marked = start || gate != nil
            if !editing && !marked { continue }
            let r: CGFloat = marked ? min(12, scale * 0.29) : valid ? 5.5 : 2.4
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if valid { ctx.stroke(dot, with: .color(NitroTheme.cyan.opacity(0.23)), lineWidth: 6) }
            let ink = start ? NitroTheme.lime : valid ? NitroTheme.cyan : marked ? color : .white.opacity(0.5)
            ctx.fill(dot, with: .color(ink))
            if marked {
                ctx.stroke(dot, with: .color(NitroTheme.background), lineWidth: 1.5)
                let number = (gate ?? 0) + 1
                let label = start ? "S" : (number <= passed ? "✓" : "\(number)")
                ctx.draw(Text(label).font(.system(size: r * 1.12, weight: .black)).foregroundColor(.black), at: p)
            }
        }
    }
}
