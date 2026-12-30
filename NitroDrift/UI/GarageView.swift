import SwiftUI

/// The existing scene stays in place between the two customization panels.
struct GarageView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var purchase: CarStyle?
    @ObservedObject private var garage = GarageStyle.shared

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 24)
            let middle = max(width * 0.30, geo.size.height * 0.45)
            let panel = min(302, max(174, (width - middle) / 2))
            let height = min(360, max(1, geo.size.height - 68))
            let compact = panel < 225 || height < 300
            VStack(spacing: 8) {
                header(narrow: width < 605)
                HStack(spacing: 0) {
                    sidePanel(width: panel, height: height, compact: compact) {
                        vehicleAndPaint(width: panel, compact: compact)
                    }
                    Spacer(minLength: 0)
                    sidePanel(width: panel, height: height, compact: compact) {
                        if garage.tab == .style {
                            styling(width: panel, compact: compact)
                        } else {
                            upgrades(compact: compact)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    NitroButton(title: "Drive", symbol: "steeringwheel", highlighted: true) {
                        session.start(.freeRide)
                    }
                    .frame(width: max(0, min(168, width - 2 * panel - 12)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .alert("Buy this car?", isPresented: Binding(
            get: { purchase != nil },
            set: { if !$0 { purchase = nil } }
        ), presenting: purchase) { style in
            Button("Buy for \(style.price.formatted()) CR") { session.selectOrBuyCar(style) }
            Button("Cancel", role: .cancel) {}
        } message: { style in
            Text("Add the \(style.title) to your garage and equip it now.")
        }
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Back to main menu")
            Text("GARAGE")
                .font(.system(size: narrow ? 17 : 22, weight: .black, design: .rounded))
                .italic()
                .tracking(1.4)
                .shadow(color: .black, radius: 5)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                tab(.tune, "Tune", "wrench.and.screwdriver.fill", narrow: narrow)
                tab(.style, "Style", "paintpalette.fill", narrow: narrow)
            }
            .padding(3)
            .background(.black.opacity(0.8), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.2)) }
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Image(systemName: "dollarsign.circle.fill").foregroundStyle(NitroTheme.cyan)
                Text("\(session.cash.formatted()) CR")
                    .font(.system(size: narrow ? 12 : 15, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, narrow ? 8 : 14)
            .frame(height: 38)
            .background(.black.opacity(0.76), in: Capsule())
        }
    }

    private func tab(_ mode: GarageStyle.Tab, _ name: String, _ symbol: String, narrow: Bool) -> some View {
        let selected = garage.tab == mode
        return Button { garage.tab = mode } label: {
            HStack(spacing: 6) {
                if !narrow { Image(systemName: symbol) }
                Text(name.uppercased())
            }
            .font(.system(size: 12, weight: .black, design: .rounded))
            .tracking(0.7)
            .frame(width: narrow ? 68 : 102, height: 38)
            .foregroundStyle(selected ? NitroTheme.background : .white)
            .background(selected ? NitroTheme.cyan : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(NitroPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sidePanel<Content: View>(width: CGFloat, height: CGFloat, compact: Bool,
                                         @ViewBuilder content: () -> Content) -> some View {
        let padding: CGFloat = compact ? 10 : 14
        return ScrollView {
            content()
                .frame(minHeight: height - 2 * padding)
                .padding(padding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: width, height: height)
        .background(LinearGradient(colors: [NitroTheme.panel.opacity(0.96), NitroTheme.background.opacity(0.93)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.15), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func section(_ name: String, _ detail: String) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 11, weight: .black, design: .rounded))
                .tracking(1.3)
                .foregroundStyle(NitroTheme.cyan)
            Spacer(minLength: 0)
            Text(detail)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func vehicleAndPaint(width: CGFloat, compact: Bool) -> some View {
        let size = min(34, (width - (compact ? 20 : 28)) / 6 - 8)
        return VStack(spacing: 0) {
            section("CARS", "\(session.ownedCarStyles.count) / \(CarStyle.allCases.count) owned")
                .padding(.bottom, 5)
            ForEach(CarStyle.allCases) { style in
                let equipped = session.carStyle == style
                let owned = session.ownedCarStyles.contains(style.rawValue)
                let affordable = session.cash >= style.price
                Button {
                    if owned { session.selectOrBuyCar(style) }
                    else { purchase = style }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: equipped ? "checkmark.circle.fill" : owned ? "car.side.fill" : "lock.fill")
                            .foregroundStyle(equipped ? NitroTheme.cyan : .white.opacity(0.55))
                        Text(style.title)
                            .font(.system(size: compact ? 13 : 15, weight: .bold, design: .rounded))
                        Spacer(minLength: 0)
                        Text(equipped ? "Equipped" : owned ? "Equip" : "\(style.price.formatted()) CR")
                            .font(.system(size: compact ? 10 : 11, weight: .bold, design: .rounded))
                            .foregroundStyle(equipped || owned || affordable ? NitroTheme.cyan : .white.opacity(0.68))
                    }
                    .font(.system(size: compact ? 12 : 14))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, compact ? 7 : 10)
                    .frame(minHeight: 38, maxHeight: .infinity)
                    .background(equipped ? NitroTheme.cyan.opacity(0.15) : .white.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        if equipped { RoundedRectangle(cornerRadius: 10).strokeBorder(NitroTheme.cyan, lineWidth: 1) }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NitroPressStyle())
                .disabled(equipped || (!owned && !affordable))
            }
            Spacer(minLength: compact ? 6 : 12)
            section("PAINT", session.paint.title)
                .padding(.bottom, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 6), spacing: 0) {
                ForEach(CarPaint.allCases) { paint in
                    let selected = session.paint == paint
                    Button { session.setPaint(paint) } label: {
                        Circle()
                            .fill(Color(uiColor: paint.color))
                            .overlay {
                                Circle().fill(LinearGradient(colors: [.white.opacity(0.38), .clear, .black.opacity(0.32)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1)
                                if selected { Circle().stroke(.white, lineWidth: 2).padding(-3) }
                            }
                            .frame(width: size, height: size)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NitroPressStyle())
                    .accessibilityLabel(paint.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func styling(width: CGFloat, compact: Bool) -> some View {
        let look = garage.look(for: session.carStyle)
        let size = min(29, (width - (compact ? 20 : 28)) / 6 - 8)
        return VStack(spacing: 0) {
            section("FINISH", look.finish.rawValue.capitalized)
            picker(GarageLook.Finish.allCases, key: \.finish, value: look.finish)
            Spacer(minLength: 5)
            section("REAR WING", look.wing.rawValue.capitalized)
            picker(GarageLook.Wing.allCases, key: \.wing, value: look.wing)
            Spacer(minLength: 5)
            section("RIMS", look.rims.rawValue.capitalized)
            swatches(GarageLook.Rims.allCases, key: \.rims, value: look.rims, size: size) { $0.color }
            Spacer(minLength: 5)
            section("UNDERGLOW", look.neon.rawValue.capitalized)
            swatches(GarageLook.Neon.allCases, key: \.neon, value: look.neon, size: size) { $0.color }
        }
    }

    private func change<Value>(_ key: WritableKeyPath<GarageLook, Value>, to option: Value) {
        var look = garage.look(for: session.carStyle)
        look[keyPath: key] = option
        garage.set(look, for: session.carStyle)
        session.feedback(.light)
    }

    private func picker<Value: Hashable & RawRepresentable>(_ choices: [Value],
                                                           key: WritableKeyPath<GarageLook, Value>,
                                                           value: Value) -> some View where Value.RawValue == String {
        HStack(spacing: 5) {
            ForEach(choices, id: \.self) { option in
                let selected = value == option
                Button { change(key, to: option) } label: {
                    Text(option.rawValue.capitalized)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.75).lineLimit(1)
                        .foregroundStyle(selected ? NitroTheme.cyan : .white)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(selected ? NitroTheme.cyan.opacity(0.16) : .white.opacity(0.065),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 9).strokeBorder(NitroTheme.cyan)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NitroPressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func swatches<Value: Hashable & RawRepresentable>(_ choices: [Value],
                                                             key: WritableKeyPath<GarageLook, Value>,
                                                             value: Value, size: CGFloat,
                                                             color: @escaping (Value) -> UIColor?) -> some View where Value.RawValue == String {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { option in
                let selected = value == option
                let tone = color(option)
                Button { change(key, to: option) } label: {
                    Circle()
                        .fill(Color(uiColor: tone ?? .clear))
                        .overlay {
                            if tone == nil {
                                Image(systemName: "nosign")
                                    .font(.system(size: size - 3, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.8))
                            } else {
                                let shine = Gradient(colors: [.white.opacity(0.46), .clear, .black.opacity(0.3)])
                                Circle().fill(LinearGradient(gradient: shine, startPoint: .topLeading,
                                                             endPoint: .bottomTrailing))
                                Circle().strokeBorder(.white.opacity(0.32))
                            }
                            if selected { Circle().stroke(.white, lineWidth: 2).padding(-3) }
                        }
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NitroPressStyle())
                .accessibilityLabel(option.rawValue.capitalized)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func upgrades(compact: Bool) -> some View {
        let grip = session.handlingAssist ? 1.04 : 0.91
        let torque = 360 + session.carStyle.rawValue * 70
        return VStack(spacing: 0) {
            section("UPGRADES", "All cars")
                .padding(.bottom, 4)
            upgrade("Handling", session.handlingLevel, session.handlingPrice(), compact, session.buyHandling) {
                "Grip \(Int(((1 + Double($0) * 0.045 / grip) * 100).rounded()))%"
            }
            Divider().overlay(.white.opacity(0.14))
            upgrade("Engine", session.engineLevel, session.enginePrice(), compact, session.buyEngine) {
                "\(torque + $0 * 34) Nm"
            }
            Divider().overlay(.white.opacity(0.14))
            upgrade("Brakes", session.brakeLevel, session.brakePrice(), compact, session.buyBrakes) {
                String(format: "%.2f m/s²", 8.1 + Double($0) * 0.24)
            }
            Divider().overlay(.white.opacity(0.14))
            upgrade("Nitro", session.nitroLevel, session.nitroPrice(), compact, session.buyNitro) {
                String(format: "%.1f s", 100 / (23 - Double($0) * 1.8))
            }
        }
    }

    private func upgrade(_ name: String, _ level: Int, _ cost: Int, _ compact: Bool,
                         _ buy: @escaping () -> Bool, stat: (Int) -> String) -> some View {
        let maxed = level >= 5
        let available = !maxed && session.cash >= cost
        let value = maxed ? stat(level) : "\(stat(level)) → \(stat(level + 1))"
        return HStack(spacing: compact ? 7 : 11) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Text(name)
                        .font(.system(size: compact ? 13 : 15, weight: .bold, design: .rounded))
                    Spacer(minLength: 0)
                    Text("\(level + 1)/6")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.72))
                }
                HStack(spacing: 3) {
                    ForEach(0..<6, id: \.self) { step in
                        Capsule().fill(step <= level ? NitroTheme.cyan : .white.opacity(0.18))
                            .frame(height: 4)
                    }
                }
                Text(value)
                    .font(.system(size: compact ? 10 : 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.78))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .accessibilityElement(children: .combine)
            Button { _ = buy() } label: {
                HStack(spacing: 4) {
                    if !maxed {
                        Image(systemName: available ? "plus" : "lock.fill")
                    }
                    Text(maxed ? "MAX" : "\(cost.formatted()) CR")
                }
                .font(.system(size: compact ? 10 : 12, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(available ? NitroTheme.background : .white.opacity(0.75))
                .frame(width: compact ? 69 : 84, height: 37)
                .background(available ? NitroTheme.cyan : .white.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10))
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel(maxed ? "\(name) fully upgraded" : "Upgrade \(name) for \(cost) credits")
            .disabled(!available)
        }
        .frame(minHeight: 56, maxHeight: .infinity)
    }
}
