import SwiftUI

/// The existing scene stays in place between the customization panels.
struct GarageView: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var purchase: CarStyle?
    @State private var lockedCup: GPCup?
    @State private var editingPlate = false
    @State private var plateText = ""
    @ObservedObject private var garage = GarageStyle.shared

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 24)
            let middle = max(width * 0.30, geo.size.height * 0.45)
            let panel = min(302, max(174, (width - middle) / 2))
            let height = min(360, max(1, geo.size.height - 68))
            let compact = panel < 225 || height < 300
            VStack(spacing: 8) {
                header(narrow: width < 675)
                HStack(spacing: 0) {
                    sidePanel(width: panel, height: height, compact: compact) {
                        vehicleAndPaint(width: panel, compact: compact)
                    }
                    Spacer(minLength: 0)
                    sidePanel(width: panel, height: height, compact: compact) {
                        switch garage.tab {
                        case .style:
                            styling(width: panel, compact: compact)
                        case .wraps:
                            wraps(width: panel, compact: compact)
                        case .plates:
                            plates(compact: compact)
                        case .tune:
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
        .alert("Grand Prix reward", isPresented: Binding(
            get: { lockedCup != nil },
            set: { if !$0 { lockedCup = nil } }
        ), presenting: lockedCup) { _ in
            Button("OK", role: .cancel) {}
        } message: { cup in
            Text("Finish first overall in the \(cup.title) on any difficulty to unlock the \(GarageLook.Wrap.prize(cup).title) wrap for all cars.")
        }
        .alert("Edit plate", isPresented: $editingPlate) {
            TextField("NITRO", text: Binding(
                get: { plateText },
                set: { plateText = GarageLook.Plate.normalize($0) }
            ))
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            Button("Save") {
                let theme = garage.look(for: session.carStyle).plate.theme
                if !plateText.isEmpty { change(\.plate, to: GarageLook.Plate(plateText, theme: theme)) }
            }
            .disabled(plateText.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use 1–6 letters (A–Z) or numbers (0–9).")
        }
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 7 : 10) {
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
                tab(.wraps, "Wraps", "square.stack.3d.up.fill", narrow: narrow)
                tab(.plates, "Plate", "rectangle.and.pencil.and.ellipsis", narrow: narrow)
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
            HStack(spacing: 4) {
                if !narrow { Image(systemName: symbol) }
                Text(name.uppercased())
            }
            .font(.system(size: 12, weight: .black, design: .rounded))
            .tracking(0.7)
            .frame(width: narrow ? 56 : 84, height: 38)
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

    private func requiredCup(for pattern: GarageLook.Wrap) -> GPCup? {
        guard let cup = pattern.prizeCup, !session.cupBook.gold(cup) else { return nil }
        return cup
    }

    private func wrapButton(_ pattern: GarageLook.Wrap, look: GarageLook, compact: Bool) -> some View {
        let selected = look.wrap == pattern
        let locked = requiredCup(for: pattern)
        return Button {
            if let locked { lockedCup = locked }
            else { change(\.wrap, to: pattern) }
        } label: {
            VStack(spacing: 2) {
                WrapSwatch(paint: session.paint, pattern: pattern, accent: look.accent)
                    .frame(height: compact ? 18 : 20)
                HStack(spacing: 3) {
                    if pattern.prizeCup != nil {
                        Image(systemName: locked == nil ? "trophy.fill" : "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.yellow)
                    }
                    Text(pattern.title)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? NitroTheme.cyan : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? NitroTheme.cyan.opacity(0.18) : .white.opacity(0.065),
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 9).strokeBorder(NitroTheme.cyan) }
            }
        }
        .buttonStyle(NitroPressStyle())
        .accessibilityLabel(pattern.title)
        .accessibilityHint(locked.map { "Locked. Win the \($0.title) on any difficulty." } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func wraps(width: CGFloat, compact: Bool) -> some View {
        let look = garage.look(for: session.carStyle)
        let size = min(29, (width - (compact ? 20 : 28)) / 6 - 8)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
        return VStack(spacing: 0) {
            section("WRAP", look.wrap.title)
                .padding(.bottom, 4)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(GarageLook.Wrap.allCases, id: \.self) { pattern in
                    wrapButton(pattern, look: look, compact: compact)
                }
            }
            Spacer(minLength: 4)
            section("ACCENT", look.accent.rawValue.capitalized)
            swatches(GarageLook.Accent.allCases, key: \.accent, value: look.accent, size: size) { $0.color }
            Spacer(minLength: 4)
            section("PRESETS", session.carStyle.title)
                .padding(.bottom, 4)
            HStack(spacing: 6) {
                ForEach(GarageStyle.slots, id: \.self) { slot in
                    preset(slot: slot, car: session.carStyle)
                }
            }
        }
    }

    private func plates(compact: Bool) -> some View {
        let plate = garage.look(for: session.carStyle).plate
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
        return VStack(spacing: 6) {
            section("REAR PLATE", session.carStyle.title)
            Button {
                plateText = plate.text
                editingPlate = true
            } label: {
                VStack(spacing: 6) {
                    Image(uiImage: VehicleFinish.plateImage(plate))
                        .resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.58), radius: 4, y: 2)
                    Label("Edit text", systemImage: "pencil")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(NitroTheme.cyan)
                }
                .padding(compact ? 6 : 10)
                .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.16)) }
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Edit plate text, \(plate.text)")
            Spacer(minLength: 0)
            section("DESIGN", plate.theme.rawValue.capitalized)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(GarageLook.Plate.Theme.allCases, id: \.self) { theme in
                    let selected = plate.theme == theme
                    let sample = GarageLook.Plate(plate.text, theme: theme)
                    Button { change(\.plate, to: sample) } label: {
                        VStack(spacing: 5) {
                            Image(uiImage: VehicleFinish.plateImage(sample))
                                .resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 2))
                                .accessibilityHidden(true)
                            Text(theme.rawValue.capitalized)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(selected ? NitroTheme.cyan : .white)
                        }
                        .padding(5)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? NitroTheme.cyan.opacity(0.18) : .white.opacity(0.065),
                                    in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            if selected { RoundedRectangle(cornerRadius: 9).strokeBorder(NitroTheme.cyan) }
                        }
                    }
                    .buttonStyle(NitroPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Spacer(minLength: 0)
            Button { change(\.plate, to: GarageLook.Plate()) } label: {
                Label("Restore stock", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(NitroPressStyle())
            .disabled(plate == GarageLook.Plate())
            .opacity(plate == GarageLook.Plate() ? 0.48 : 1)
        }
    }

    @ViewBuilder
    private func preset(slot: Int, car: CarStyle) -> some View {
        if let entry = garage.preset(slot: slot, for: car) {
            let equipped = entry.look == garage.look(for: car) && entry.paint == session.paint
            Menu {
                Button {
                    if let cup = requiredCup(for: entry.look.wrap) {
                        lockedCup = cup
                        return
                    }
                    garage.set(entry.look, for: car)
                    session.setPaint(entry.paint)
                } label: {
                    Label("Load \(entry.paint.title) · \(entry.look.wrap.title)", systemImage: "arrow.down.circle")
                }
                .disabled(equipped)
                Button {
                    garage.save(slot: slot, for: car, paint: session.paint)
                    session.feedback(.light)
                } label: {
                    Label("Replace with current look", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(equipped)
                Button(role: .destructive) {
                    garage.remove(slot: slot, for: car)
                } label: {
                    Label("Delete preset", systemImage: "trash")
                }
            } label: {
                VStack(spacing: 4) {
                    WrapSwatch(paint: entry.paint, pattern: entry.look.wrap, accent: entry.look.accent)
                        .frame(height: 15)
                    HStack(spacing: 4) {
                        Text("0\(slot + 1)")
                        Image(systemName: "ellipsis")
                    }
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(equipped ? NitroTheme.cyan : .white)
                }
                .padding(5)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 9))
            }
            .accessibilityLabel("Preset \(slot + 1), \(entry.paint.title), \(entry.look.wrap.title)")
        } else {
            Button {
                garage.save(slot: slot, for: car, paint: session.paint)
                session.feedback(.light)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "plus")
                    Text("Save \(slot + 1)")
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .buttonStyle(NitroPressStyle())
            .accessibilityLabel("Save current paint and style to preset \(slot + 1)")
        }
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

/// Draw small previews from the paint and accent without rendering a second
/// car or decoding any textures when the selected color changes.
private struct WrapSwatch: View {
    let paint: CarPaint
    let pattern: GarageLook.Wrap
    let accent: GarageLook.Accent

    var body: some View {
        let base = Color(uiColor: paint.color)
        let ink = Color(uiColor: accent.color)
        return Canvas { context, size in
            let w = size.width, h = size.height
            let full = Path(CGRect(origin: .zero, size: size))
            context.fill(full, with: .color(base))
            func band(_ x: CGFloat, _ width: CGFloat, slope: CGFloat = 0) {
                var line = Path()
                line.move(to: CGPoint(x: (x + slope) * w, y: 0))
                line.addLine(to: CGPoint(x: (x + slope + width) * w, y: 0))
                line.addLine(to: CGPoint(x: (x + width) * w, y: h))
                line.addLine(to: CGPoint(x: x * w, y: h))
                line.closeSubpath()
                context.fill(line, with: .color(ink))
            }
            switch pattern {
            case .stock: break
            case .twin:
                band(0.29, 0.16)
                band(0.55, 0.16)
            case .offset:
                band(0.18, 0.22)
                band(0.45, 0.05)
            case .slash:
                band(0.08, 0.075, slope: 0.32)
                band(0.21, 0.29, slope: 0.32)
            case .fade:
                context.fill(full, with: .linearGradient(Gradient(colors: [base, ink]),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            case .grid:
                let cell = h / 3
                var squares = Path()
                for i in 0..<16 {
                    for j in 0..<3 where (i + j).isMultiple(of: 2) {
                        squares.addRect(CGRect(x: w - CGFloat(i + 1) * cell, y: CGFloat(j) * cell,
                                               width: cell, height: cell))
                    }
                }
                context.fill(squares, with: .linearGradient(Gradient(colors: [ink.opacity(0), ink]),
                    startPoint: .zero, endPoint: CGPoint(x: w * 0.65, y: 0)))
            case .strobe:
                for i in 0..<5 {
                    let width = 0.16 * CGFloat(i + 1) * 0.16
                    band(0.1 + CGFloat(i) * 0.16 - width * 0.5, width, slope: 0.13)
                }
            case .arrow:
                var arrows = Path()
                let step = w / 3
                for i in 0..<3 {
                    let x = CGFloat(i) * step
                    let thickness = step * 0.39
                    let tip = x + step * 0.55
                    arrows.move(to: CGPoint(x: x, y: 0))
                    arrows.addLine(to: CGPoint(x: tip, y: h / 2))
                    arrows.addLine(to: CGPoint(x: x, y: h))
                    arrows.addLine(to: CGPoint(x: x + thickness, y: h))
                    arrows.addLine(to: CGPoint(x: tip + thickness, y: h / 2))
                    arrows.addLine(to: CGPoint(x: x + thickness, y: 0))
                    arrows.closeSubpath()
                }
                context.fill(arrows, with: .color(ink))
            case .eclipse:
                let scale = h / 1.8
                let center = CGPoint(x: w / 2, y: h / 2)
                func disc(_ radius: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> Path {
                    Path(ellipseIn: CGRect(x: center.x + (dx - radius) * scale,
                                           y: center.y + (dy - radius) * scale,
                                           width: 2 * radius * scale, height: 2 * radius * scale))
                }
                context.fill(disc(0.52), with: .color(ink))
                context.fill(disc(0.45, dx: 0.04, dy: -0.15), with: .color(base))
                context.stroke(disc(0.665), with: .color(ink), lineWidth: scale * 0.08)
                for side: CGFloat in [-1, 1] {
                    let y = center.y + (0.81 * side - 0.045) * scale
                    context.fill(Path(CGRect(x: 0, y: y, width: w, height: 0.09 * scale)), with: .color(ink))
                }
            }
        }
        .overlay(LinearGradient(colors: [.white.opacity(0.3), .clear, .black.opacity(0.32)],
                                startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.2)) }
        .accessibilityHidden(true)
    }
}
