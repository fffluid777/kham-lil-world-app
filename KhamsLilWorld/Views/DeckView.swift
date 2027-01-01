import SwiftUI

/// The DJ deck. Swipe up on the song screen to open it.
struct DeckView: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var player = player
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                HStack(spacing: 10) {
                    preset("Slowed", speed: 0.85, pitch: -2, reverb: 0.5)
                    preset("Normal", speed: 1, pitch: 0, reverb: 0)
                    preset("Sped up", speed: 1.2, pitch: 3, reverb: 0)
                }

                HStack(spacing: 10) {
                    effect("Drop", icon: "bolt.fill", color: Theme.warm, action: player.drop)
                    effect("Brake", icon: "hand.raised.fill", color: Color(hex: 0xF2A7C3), action: player.brake)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Loop beats").font(.subheadline.weight(.semibold))
                    HStack(spacing: 10) {
                        ForEach([1.0, 2, 4, 8], id: \.self) { beats in
                            loopButton(beats)
                        }
                    }
                }

                knob("Speed", value: $player.speed, range: 0.5...1.5, neutral: 1,
                     label: String(format: "%.2fx", player.speed))
                knob("Pitch", value: $player.pitch, range: -6...6, neutral: 0, step: 1,
                     label: player.pitch == 0 ? "Original key" : String(format: "%+.0f semitones", player.pitch))
                knob("Filter", value: $player.filter, range: -1...1, neutral: 0,
                     label: abs(player.filter) < 0.03 ? "Off" : (player.filter < 0 ? "Muffled" : "Thin"))
                knob("Echo", value: $player.echo, range: 0...1, neutral: 0, label: percent(player.echo))
                knob("Space", value: $player.reverb, range: 0...1, neutral: 0, label: percent(player.reverb))
            }
            .foregroundStyle(Theme.text)
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background)
        .sensoryFeedback(.impact(weight: .heavy), trigger: player.runningEffect) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: player.loopBeats)
        .sensoryFeedback(.selection, trigger: player.pitch)
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let song = player.current {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !player.isPlaying)) { tl in
                    ArtworkView(song: song, size: 64, disc: true,
                                spin: reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate * 60)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("DJ deck").font(Theme.display(24))
                Text(tempo).font(.footnote).foregroundStyle(Theme.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            Button("Reset", action: player.resetDeck)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14).frame(height: 44)
                .background(Capsule().fill(Theme.surface))
                .buttonStyle(BounceStyle())
        }
    }

    private var tempo: String {
        guard let bpm = player.current?.bpm else { return "No clear beat found yet" }
        return "\(Int((bpm * Double(player.speed)).rounded())) BPM"
    }

    private func percent(_ x: Float) -> String { x < 0.01 ? "Off" : "\(Int((x * 100).rounded()))%" }

    private func preset(_ name: String, speed: Float, pitch: Float, reverb: Float) -> some View {
        let on = abs(player.speed - speed) < 0.005 && player.pitch == pitch && abs(player.reverb - reverb) < 0.01
        return Button {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
                player.speed = speed
                player.pitch = pitch
                player.reverb = reverb
            }
        } label: {
            Text(name).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(on ? Theme.background : Theme.text)
                .background(Capsule().fill(on ? Theme.accent : Theme.surface))
        }
        .buttonStyle(BounceStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func effect(_ name: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        let on = player.runningEffect == name
        return Button(action: action) {
            Label(name, systemImage: icon)
                .font(Theme.display(22))
                .frame(maxWidth: .infinity, minHeight: 84)
                .foregroundStyle(Theme.background)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(color))
                .scaleEffect(on ? 1.04 : 1)
                .rotationEffect(.degrees(on && !reduceMotion ? -2 : 0))
                .animation(on && !reduceMotion
                           ? .easeInOut(duration: player.beatSeconds / 2).repeatForever(autoreverses: true)
                           : .spring(response: 0.3), value: on)
        }
        .buttonStyle(BounceStyle(scale: 0.88))
        .disabled(!player.isPlaying)
        .opacity(player.isPlaying ? 1 : 0.45)
    }

    private func loopButton(_ beats: Double) -> some View {
        let on = player.loopBeats == beats
        return Button { player.toggleLoop(beats: beats) } label: {
            Text("\(Int(beats))").font(Theme.display(22))
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(on ? Theme.background : Theme.text)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(on ? Color(hex: 0x7CE0C3) : Theme.surface))
        }
        .buttonStyle(BounceStyle(scale: 0.85))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: on)
        .accessibilityLabel("Loop \(Int(beats)) beats")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func knob(_ name: String, value: Binding<Float>, range: ClosedRange<Float>, neutral: Float,
                      step: Float = 0.01, label: String) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(label).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            Slider(value: value, in: range, step: step) { Text(name) }
                .tint(value.wrappedValue == neutral ? Theme.secondary : Theme.accent)
        }
    }
}

extension Player {
    /// What's happening with karaoke, in words.
    var karaokeNote: String {
        guard karaoke else { return "Turns the singer down so you can take over" }
        switch karaokeState {
        case .working, nil: return "Taking the singer out…"
        case .ready: return "The singer's out. Your turn"
        case .mono: return "This song is the same in both ears, so the singer can't be taken out"
        case .failed: return "That didn't work for this song"
        }
    }
}

/// Loudness and vocals.
struct SoundView: View {
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var player = player
        VStack(alignment: .leading, spacing: 22) {
            Text("Sound").font(Theme.display(24))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Boost").font(.headline)
                    Spacer()
                    Text(boostLabel).font(.caption)
                        .foregroundStyle(player.boostDB > 6 ? Theme.warm : Theme.secondary)
                }
                Slider(value: $player.boostDB, in: 0...12, step: 1) { Text("Boost") }
                    .tint(player.boostDB > 6 ? Theme.warm : Theme.accent)
            }
            Toggle(isOn: $player.clearVocals) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clear vocals").font(.headline)
                    Text("Brings voices forward and cuts the mud").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Toggle(isOn: $player.karaoke) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Karaoke").font(.headline)
                    Text(player.karaokeNote).font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Toggle(isOn: $player.smoothMixing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smooth mixing").font(.headline)
                    Text("Blends each song into the next, on the beat").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .tint(Theme.accent)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.text)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private var boostLabel: String {
        let db = Int(player.boostDB)
        if db == 0 { return "Off" }
        return db > 6 ? "+\(db) dB, loud, protect your ears" : "+\(db) dB"
    }
}
