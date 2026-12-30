import SwiftUI

extension NitroTheme {
    static let lime = Color(red: 0.76, green: 1, blue: 0.32)
    static let gold = Color(red: 1, green: 0.76, blue: 0.23)
}

/// Both entry points share this board. Opening it in Free Ride pauses the
/// action, and accepting a route resumes at the same spot without reloading.
struct DispatchBoard: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var selection: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let jobs = DeliveryJob.all
    private var selected: DeliveryJob {
        if let live = session.delivery { return live.job }
        if let selection, let job = jobs.first(where: { $0.id == selection }) { return job }
        return jobs.first(where: { session.deliveryRecords[$0.id] == nil }) ?? jobs[0]
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 680 || geo.size.height < 345
            let job = selected
            let pad: CGFloat = compact ? 10 : 18
            let gap: CGFloat = compact ? 8 : 14
            let width = geo.size.width - pad * 2 - gap * 2
            VStack(spacing: 9) {
                HStack(spacing: 10) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.headline.bold())
                            .frame(width: 42, height: 42)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }.accessibilityLabel("Back")
                    Text("DISPATCH").font(.system(size: 25, weight: .black)).fontWidth(.condensed).italic()
                    Spacer(minLength: 0)
                    services(job, compact: compact)
                    Spacer(minLength: 0)
                    Label("\(session.deliveryRecords.count)/\(jobs.count)", systemImage: "checkmark.seal.fill")
                    Text("·").opacity(0.48)
                    Text("\(session.cash.formatted()) CR").foregroundStyle(NitroTheme.lime)
                }.font(.system(size: 12, weight: .heavy, design: .monospaced))
                HStack(alignment: .top, spacing: gap) {
                    VStack(spacing: 8) {
                        ForEach(jobs.filter { $0.service == job.service }) { item in
                            jobButton(item, selected: item.id == job.id, compact: compact)
                        }
                    }.frame(width: width * 0.303)
                    map(job, compact: compact).frame(width: width * 0.385)
                    detail(job, compact: compact).frame(width: width * 0.312)
                }
            }
            .padding(.horizontal, pad).padding(.vertical, compact ? 8 : 13)
            .background(NitroTheme.background.opacity(0.92).ignoresSafeArea())
            .lineLimit(1).minimumScaleFactor(0.72)
            .buttonStyle(NitroPressStyle())
            .accessibilityAction(.escape) { back() }
        }
    }

    private func services(_ selected: DeliveryJob, compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(DeliveryJob.Service.allCases, id: \.self) { service in
                let active = service == selected.service
                Button {
                    let group = jobs.filter { $0.service == service }
                    let unplayed = group.first { session.deliveryRecords[$0.id] == nil }
                    selection = (unplayed ?? group.first)?.id
                } label: {
                    Text(service.rawValue)
                        .font(.system(size: compact ? 12 : 14, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? NitroTheme.background : .white.opacity(0.82))
                        .frame(width: compact ? 60 : 79, height: 36)
                        .background(active ? NitroTheme.lime : .clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .disabled(session.delivery != nil)
            }
        }.padding(3).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
    }

    private func jobButton(_ job: DeliveryJob, selected: Bool, compact: Bool) -> some View {
        let ink = selected ? NitroTheme.background : Color.white
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { selection = job.id }
        } label: {
            HStack(spacing: compact ? 6 : 10) {
                Image(systemName: job.service.icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(selected ? ink : NitroTheme.lime).frame(width: 18)
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.name).font(.system(size: compact ? 13 : 15, weight: .heavy, design: .rounded))
                    Text("\(job.meters) m  ·  \(job.seconds) s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).opacity(0.79)
                    Text("\(job.pay) CR")
                        .font(.system(size: 11, weight: .black, design: .monospaced))
                        .foregroundStyle(selected ? ink : NitroTheme.lime)
                }
                Spacer(minLength: 0)
                if let score = session.deliveryRecords[job.id] {
                    Image(systemName: score.bonusEarned ? "star.fill" : "checkmark.circle.fill")
                        .foregroundStyle(selected ? ink : NitroTheme.gold)
                }
            }.foregroundStyle(ink)
                .padding(.horizontal, compact ? 8 : 12)
                .frame(maxHeight: .infinity)
                .background(
                    selected ? NitroTheme.lime : .white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        }
        .disabled(session.delivery != nil)
        .opacity(session.delivery != nil && !selected ? 0.48 : 1)
    }

    private func map(_ job: DeliveryJob, compact: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label("\(job.meters) m", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill")
                Spacer(minLength: 3)
                Label("\(job.seconds) s", systemImage: "stopwatch.fill")
            }
            .foregroundStyle(NitroTheme.lime)
            .font(.system(size: 13, weight: .black, design: .monospaced))
            .padding(.horizontal, 12).padding(.top, 12)
            DeliveryMap(job: job)
                .id(job.id).transition(.opacity)
            HStack {
                Label("Pickup", systemImage: "circle.fill").foregroundStyle(NitroTheme.lime)
                Spacer()
                Label("Drop-off", systemImage: "flag.checkered").foregroundStyle(NitroTheme.orange)
            }.font(.system(size: compact ? 10 : 12, weight: .heavy, design: .rounded)).padding(
                [.horizontal, .bottom], 12)
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.15, blue: 0.20), NitroTheme.panel],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 17)
        )
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(NitroTheme.lime.opacity(0.2)) }
    }

    private func detail(_ job: DeliveryJob, compact: Bool) -> some View {
        let record = session.deliveryRecords[job.id]
        return VStack(alignment: .leading, spacing: compact ? 6 : 9) {
            Text(job.name.uppercased()).font(.system(size: compact ? 18 : 23, weight: .black))
                .italic().fontWidth(.condensed)
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                    ForEach(job.stops.indices, id: \.self) { i in
                        HStack(spacing: 8) {
                            Image(
                                systemName: i == 0
                                    ? "circle.fill" : i == job.stops.count - 1 ? "flag.checkered" : "\(i).circle.fill"
                            )
                            .foregroundStyle(i == 0 ? NitroTheme.lime : NitroTheme.orange).frame(width: 15)
                            Text(job.stops[i].name)
                            if i < (session.delivery?.index ?? 0) {
                                Image(systemName: "checkmark").foregroundStyle(NitroTheme.lime)
                            }
                        }.font(.system(size: compact ? 12 : 14, weight: .bold, design: .rounded))
                    }
                    Divider().overlay(.white.opacity(0.18))
                    Text("Drive through each stop. The timer starts at pickup.")
                        .font(.system(size: compact ? 11 : 12)).foregroundStyle(.white.opacity(0.78))
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    Label("+\(job.bonus) CR BONUS", systemImage: "star.fill")
                        .foregroundStyle(NitroTheme.gold).font(.system(size: 11, weight: .black, design: .monospaced))
                    Text(job.bonusRule).lineLimit(2)
                        .font(.system(size: compact ? 11 : 13, weight: .semibold, design: .rounded))
                    if let record {
                        Text(String(format: "BEST %.2fs  ·  %d RUNS", record.best, record.deliveries))
                            .foregroundStyle(NitroTheme.cyan).font(
                                .system(size: 11, weight: .bold, design: .monospaced))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize)
            if session.delivery != nil {
                Button("Cancel job") { session.cancelDelivery() }
                    .foregroundStyle(NitroTheme.orange).font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            Button {
                if session.delivery != nil {
                    session.togglePause()
                } else {
                    session.accept(job)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(session.delivery == nil ? "ACCEPT" : "RESUME").font(.system(size: 16, weight: .black))
                        .italic()
                    Spacer(minLength: 1)
                    if session.delivery == nil {
                        Text("\(job.pay) CR").font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundStyle(NitroTheme.background)
                .padding(.horizontal, 10).frame(height: compact ? 44 : 50)
                .background(NitroTheme.lime, in: RoundedRectangle(cornerRadius: 12))
            }
        }.padding(.vertical, 2)
    }
}

private struct DeliveryMap: View {
    let job: DeliveryJob
    var body: some View {
        Canvas { context, size in
            let points = job.path
            let x = points.map(\.x)
            let z = points.map(\.z)
            let left = x.min() ?? 0
            let right = x.max() ?? 0
            let top = z.min() ?? 0
            let bottom = z.max() ?? 0
            let scale = min(size.width / (right - left + 180), size.height / (bottom - top + 180))
            let origin = CGPoint(
                x: size.width * 0.5 - (left + right) * 0.5 * scale,
                y: size.height * 0.5 - (top + bottom) * 0.5 * scale)
            func point(_ x: Double, _ z: Double) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + z * scale)
            }
            var lots = context
            lots.translateBy(x: origin.x, y: origin.y)
            lots.scaleBy(x: scale, y: scale)
            lots.fill(MiniMapView.lots, with: .color(.white.opacity(0.047)))
            lots.fill(MiniMapView.roofs, with: .color(.white.opacity(0.073)))
            var streets = Path()
            for v in CityMapGeometry.roads {
                streets.move(to: point(v, -515))
                streets.addLine(to: point(v, 515))
                streets.move(to: point(-515, v))
                streets.addLine(to: point(515, v))
            }
            context.stroke(streets, with: .color(.white.opacity(0.17)), lineWidth: max(3, 18 * scale))
            var trace = Path()
            trace.addLines(points.map { point($0.x, $0.z) })
            context.stroke(
                trace, with: .color(NitroTheme.lime.opacity(0.2)),
                style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
            context.stroke(
                trace, with: .color(NitroTheme.lime),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            for (i, stop) in job.stops.enumerated() {
                let p = point(stop.point.x, stop.point.z)
                let pin = Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
                context.fill(pin, with: .color(i == 0 ? NitroTheme.lime : NitroTheme.orange))
                context.stroke(pin, with: .color(.black), lineWidth: 1)
                let label = i == 0 ? "P" : i == job.stops.count - 1 ? "⚑" : String(i)
                context.draw(Text(label).font(.system(size: 11, weight: .black)).foregroundColor(.black), at: p)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10)).padding(9).accessibilityLabel(
            "Delivery from " + job.stops[0].name + " to " + (job.stops.last?.name ?? ""))
    }
}
