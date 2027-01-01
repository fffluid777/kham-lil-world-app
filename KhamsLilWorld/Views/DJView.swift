import SwiftUI

/// Type a vibe, get a set. The blob is the DJ: it moves while they talk.
struct DJView: View {
    @Environment(DJ.self) private var dj
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var shown = false
    @FocusState private var typing: Bool

    private let ideas = ["Late night drive", "Gym", "Chill", "My favorites", "Heartbreak", "Songs I never played", "Surprise me"]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
                .onTapGesture { typing = false }
            VStack(spacing: 16) {
                topBar
                GeometryReader { geo in
                    let side = min(geo.size.width * 0.8, geo.size.height)
                    DJBlob(color: dj.persona.color, talking: dj.isTalking)
                        .overlay {
                            Text(dj.persona.name).font(Theme.display(max(18, side * 0.17)))
                                .foregroundStyle(Theme.background)
                                .contentTransition(.opacity)
                        }
                        .frame(width: side, height: side)
                        .scaleEffect(shown ? 1 : 0.2)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .accessibilityHidden(true)
                captionText
                if !typing {
                    personas
                    if player.current != nil { nowPlaying }
                }
                suggestions
                field
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: dj.persona)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: typing)
        .sensoryFeedback(.selection, trigger: dj.persona.id)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.6)) { shown = true }
            // Don't talk over music that's already going.
            if !player.isPlaying { dj.greet() }
        }
    }

    private var topBar: some View {
        @Bindable var dj = dj
        return HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel("Close")
            Spacer()
            Text(dj.isOn ? "\(dj.persona.name) is on the decks" : "Your DJ")
                .font(.footnote).foregroundStyle(Theme.secondary)
            Spacer()
            Button { dj.voiceOn.toggle() } label: {
                Image(systemName: dj.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(BounceStyle())
            .accessibilityLabel(dj.voiceOn ? "Turn DJ voice off" : "Turn DJ voice on")
        }
        .foregroundStyle(Theme.text)
    }

    /// Words light up as they're said.
    private var captionText: some View {
        let full = dj.caption
        let cut = String.Index(utf16Offset: min(dj.spoken, full.utf16.count), in: full)
        return (Text(full[..<cut]).foregroundStyle(Theme.text) + Text(full[cut...]).foregroundStyle(Theme.secondary.opacity(0.6)))
            .font(.system(size: 21, weight: .bold, design: .rounded))
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 80)
            .animation(.easeOut(duration: 0.15), value: dj.spoken)
            .accessibilityLabel(full)
    }

    private var personas: some View {
        HStack(spacing: 0) {
            ForEach(DJPersona.all) { p in
                let on = p == dj.persona
                Button { dj.choose(p) } label: {
                    VStack(spacing: 6) {
                        Circle().fill(p.color)
                            .frame(width: on ? 46 : 36, height: on ? 46 : 36)
                            .overlay(Circle().stroke(Theme.text, lineWidth: on ? 2.5 : 0).padding(-4))
                            .frame(height: 54)
                        Text(p.name).font(.caption.weight(on ? .bold : .medium))
                            .foregroundStyle(on ? Theme.text : Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BounceStyle(scale: 0.8))
                .accessibilityLabel("\(p.name), \(p.style)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var nowPlaying: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                ArtworkView(song: song, size: 44, disc: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(song.artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button(action: player.next) { Image(systemName: "forward.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel("Next")
            }
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(Theme.text)
            .buttonStyle(BounceStyle(scale: 0.8))
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        }
    }

    private var suggestions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(ideas, id: \.self) { idea in
                    Button { send(idea) } label: {
                        Text(idea).font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14).frame(height: 40)
                            .foregroundStyle(Theme.text)
                            .background(Capsule().stroke(Theme.line, lineWidth: 1.5))
                    }
                    .buttonStyle(BounceStyle())
                }
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $text, prompt: Text("What's the vibe?").foregroundStyle(Theme.secondary))
                .focused($typing)
                .submitLabel(.send)
                .onSubmit { send(text) }
                .foregroundStyle(Theme.text)
                .frame(minHeight: 52)
            Button { send(text) } label: {
                Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(dj.persona.color))
                    .foregroundStyle(Theme.background)
            }
            .buttonStyle(BounceStyle(scale: 0.8))
            .disabled(text.nonEmpty == nil)
            .opacity(text.nonEmpty == nil ? 0.4 : 1)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 5)
        .background(Capsule().fill(Theme.surface))
    }

    private func send(_ request: String) {
        guard let request = request.nonEmpty else { return }
        typing = false
        text = ""
        dj.ask(request)
    }
}

/// A soft wobbling shape in the DJ's color.
struct DJBlob: View {
    let color: Color
    let talking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var energy: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            // Syllable-like bumps while talking.
            let beat: Double = reduceMotion ? 0 : abs(sin(t * 7.3) * sin(t * 3.1))
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    layer(i, t: t, beat: beat)
                }
            }
        }
        .onChange(of: talking, initial: true) { _, now in
            withAnimation(.easeInOut(duration: 0.35)) { energy = now ? 1 : 0 }
        }
    }

    private func layer(_ i: Int, t: Double, beat: Double) -> some View {
        let n = Double(i)
        let e = Double(energy)
        let opacities: [Double] = [0.18, 0.35, 1]
        let sizes: [Double] = [1, 0.88, 0.74]
        let phase: Double = t * (0.9 + n * 0.25) + n * 2
        let wobble: Double = 0.035 + e * (0.03 + 0.05 * beat)
        let swell: Double = 1 + e * beat * 0.035 * (3 - n)
        return BlobShape(phase: phase, wobble: wobble)
            .fill(color.opacity(opacities[i]))
            .scaleEffect(CGFloat(sizes[i] * swell))
    }
}

private struct BlobShape: Shape {
    var phase: Double
    var wobble: Double
    var animatableData: Double {
        get { wobble }
        set { wobble = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 * 0.86
        var p = Path()
        for i in 0...90 {
            let a = Double(i) / 90 * 2 * .pi
            let wave1: Double = sin(a * 3 + phase)
            let wave2: Double = 0.6 * sin(a * 5 - phase * 1.4)
            let wave3: Double = 0.4 * sin(a * 2 + phase * 0.7)
            let r: Double = Double(radius) * (1 + wobble * (wave1 + wave2 + wave3))
            let point = CGPoint(x: Double(center.x) + cos(a) * r, y: Double(center.y) + sin(a) * r)
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.closeSubpath()
        return p
    }
}
