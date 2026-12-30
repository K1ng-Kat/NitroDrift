import SwiftUI

struct DriveSettings: View {
    @ObservedObject var session: GameSession
    let back: () -> Void
    @State private var tab = 0
    private let sections = ["Display", "Driving", "Sound"]
    private let icons = ["display", "steeringwheel", "speaker.wave.2.fill"]

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) {
                        Button(action: back) {
                            Image(systemName: "chevron.left").font(.headline.bold())
                                .frame(width: 44, height: 44).background(
                                    .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        }.accessibilityLabel("Back")
                        Text("SETTINGS").font(.system(size: 22, weight: .black)).fontWidth(.condensed).italic()
                    }.padding(.bottom, 8)
                    ForEach(sections.indices, id: \.self) { i in
                        Button {
                            tab = i
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: icons[i]).frame(width: 24)
                                Text(sections[i]).bold()
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(tab == i ? NitroTheme.background : Color.white)
                            .padding(.horizontal, 12).frame(height: 46)
                            .background(
                                tab == i ? NitroTheme.cyan : Color.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 11))
                        }
                    }
                    Spacer()
                    Text("SAVED ON DEVICE").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .buttonStyle(NitroPressStyle())
                .frame(width: min(225, geo.size.width * 0.27))
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if tab == 0 { display }
                        if tab == 1 { driving }
                        if tab == 2 { sound }
                    }
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .tint(NitroTheme.cyan)
                    .padding(16)
                }
                .id(tab).scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity)
                .background(NitroTheme.panel.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(14)
            .background(NitroTheme.background.opacity(0.76).ignoresSafeArea())
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.67))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var display: some View {
        HStack(spacing: 25) {
            Toggle("120 FPS", isOn: Binding(get: { session.highFrameRateEnabled }, set: session.setHighFrameRate))
            Toggle("FPS counter", isOn: $session.showFPS)
        }.lineLimit(1).minimumScaleFactor(0.75)
        caption("120 FPS targets high-refresh displays. Balanced reduces power use.")
        Divider()
        Picker("Graphics", selection: Binding(get: { session.graphicsQuality }, set: session.setQuality)) {
            ForEach(GraphicsQuality.allCases) { Text($0.label).tag($0) }
        }.pickerStyle(.segmented)
        Picker("Time of day", selection: Binding(get: { session.timeOfDay }, set: session.setTimeOfDay)) {
            ForEach(StreetTimeOfDay.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Picker("Weather", selection: Binding(get: { session.weather }, set: session.setWeather)) {
            ForEach(StreetWeatherMode.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
        Toggle("Gameplay motion blur", isOn: $session.blurEnabled)
        Toggle(
            "Water refraction · Ultra rain",
            isOn: Binding(get: { session.screenRefractionEnabled }, set: session.setRefraction)
        )
        .disabled(session.graphicsQuality != .ultra || session.weather != .rain)
    }

    @ViewBuilder private var driving: some View {
        Toggle("Easy Drive · auto accelerate", isOn: Binding(get: { session.easyDrive }, set: session.setEasyDrive))
        Toggle("Handling assist", isOn: Binding(get: { session.handlingAssist }, set: session.setAssist))
        Toggle("Free Ride skill chains", isOn: $session.skillsEnabled)
        caption("Link drifts, nitro, near misses and fast runs. Go four seconds without a skill to bank credits. A crash breaks the chain.")
        Toggle("Race your best ghost", isOn: $session.ghostEnabled)
        caption("Replay your fastest clean finish in Street Series, Sprint, City Tour, Speed Traps and Route Lab. Reset restarts custom races.")
        Toggle("Haptic feedback", isOn: Binding(get: { session.hapticsEnabled }, set: session.setHaptics))
        Picker("Speedometer", selection: $session.useMPH) {
            Text("km/h").tag(false)
            Text("mph").tag(true)
        }.pickerStyle(.segmented)
        caption(
            "Event targets stay in metric. Hold Brake through a stop to reverse. Release it in Easy Drive to accelerate again."
        )
        Divider()
        Text("Controller")
        caption(
            "Left stick steers. Right trigger accelerates. Hold the left trigger to brake and reverse. Use A for nitro and X to drift."
        )
        caption("Pause and tap Photo to hide the controls for a screenshot. Tap the screen to return.")
    }

    @ViewBuilder private var sound: some View {
        Toggle("Engine & effects", isOn: Binding(get: { session.soundEnabled }, set: session.setSound))
        volume($session.engineVolume, label: "Engine & effects volume").disabled(!session.soundEnabled)
        Divider()
        Toggle("Soundtrack", isOn: Binding(get: { session.musicEnabled }, set: session.setMusic))
        volume($session.musicVolume, label: "Soundtrack volume").disabled(!session.musicEnabled)
    }

    private func volume(_ amount: Binding<Double>, label: String) -> some View {
        HStack {
            Image(systemName: "speaker.fill")
            Slider(value: amount, in: 0...1, step: 0.01).accessibilityLabel(label)
            Text("\(Int((amount.wrappedValue*100).rounded()))%").monospacedDigit().frame(width: 48)
        }
    }
}
