#if os(iOS) && canImport(SwiftUI) && canImport(WebRTC)
import NexusDesignSystem
import SwiftUI
import UIKit
@preconcurrency import WebRTC

public struct NexusActiveCallView: View {
    @Bindable private var model: NexusCallPresentationModel
    private let videoTracks: NexusCallVideoTrackBridge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        model: NexusCallPresentationModel,
        videoTracks: NexusCallVideoTrackBridge
    ) {
        self.model = model
        self.videoTracks = videoTracks
    }

    public var body: some View {
        Group {
            if let state = model.state {
                callContent(state)
                    .transition(
                        NexusMotion.presentationTransition(
                            reduceMotion: reduceMotion
                        )
                    )
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .preferredColorScheme(.dark)
        .animation(
            NexusLiquidMotion.present(reduceMotion: reduceMotion),
            value: model.state?.id
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: model.state?.phase
        )
        .task(id: model.state?.phase) {
            guard let state = model.state, state.phase == .ended else {
                return
            }
            let delay = NexusCallMotionPolicy.endDismissDelayMilliseconds(
                reduceMotion: reduceMotion
            )
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(delay))
            }
            guard !Task.isCancelled,
                  model.state?.id == state.id,
                  model.state?.phase == .ended
            else { return }
            dismiss()
        }
    }

    private func callContent(_ state: NexusActiveCallState) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            mediaBackground(state)
                .transition(.opacity)
            LinearGradient(
                colors: [.black.opacity(0.58), .clear, .black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            GeometryReader { geometry in
              ScrollView {
               VStack(spacing: 18) {
                VStack(spacing: 8) {
                    Text(state.peerLabel)
                        .font(.largeTitle.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    phaseStatus(state)
                }
                .padding(.top, 42)
                .padding(.horizontal, 28)

                Spacer(minLength: 12)
                if !showsRemoteVideo(state) {
                    peerPresentation(state)
                    Spacer(minLength: 12)
                }

                if state.mediaType == .video,
                   state.isCameraEnabled,
                   let local = videoTracks.localTrack,
                   RTCMTLVideoView.isMetalAvailable()
                {
                    NexusRTCVideoRenderer(reference: local, mirrored: true)
                        .frame(width: 112, height: 158)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(.white.opacity(0.28), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 22)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .scale(scale: 0.92, anchor: .bottomTrailing)
                                    .combined(with: .opacity)
                        )
                        .accessibilityLabel(copy("Предпросмотр вашей камеры", "Your camera preview"))
                }

                controls(state)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 28)
               }
               .frame(maxWidth: .infinity)
               .frame(minHeight: geometry.size.height)
              }
              .scrollIndicators(.hidden)
              .scrollBounceBehavior(.basedOnSize)
            }
        }
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: state.phase
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: state.isCameraEnabled
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: state.hasRemoteVideo
        )
        .scaleEffect(
            state.phase == .ended && !reduceMotion ? 0.985 : 1
        )
        .opacity(state.phase == .ended ? 0.32 : 1)
    }

    private func showsRemoteVideo(_ state: NexusActiveCallState) -> Bool {
        state.mediaType == .video && videoTracks.remoteTrack != nil && RTCMTLVideoView.isMetalAvailable()
    }

    @ViewBuilder
    private func mediaBackground(_ state: NexusActiveCallState) -> some View {
        if showsRemoteVideo(state), let remote = videoTracks.remoteTrack {
            NexusRTCVideoRenderer(reference: remote, mirrored: false)
                .ignoresSafeArea()
                .transition(.opacity)
                .accessibilityLabel(copy("Видео собеседника", "Remote video"))
        } else {
            LinearGradient(colors: [Color(red: 0.09, green: 0.14, blue: 0.24), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        }
    }

    private func peerPresentation(_ state: NexusActiveCallState) -> some View {
        VStack(spacing: 20) {
            NexusPulseHalo(isActive: NexusCallMotionPolicy.showsHalo(for: state.phase),
                           color: state.phase == .connecting ? NexusColor.violet : NexusColor.electricBlue,
                           lineWidth: 2, scale: 1.16) { peerAvatar(state) }
            Text(state.mediaType == .video ? copy("Ожидаем видео", "Waiting for video") : copy("Аудиозвонок", "Voice call"))
                .font(.subheadline).foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func peerAvatar(_ state: NexusActiveCallState) -> some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.11))
            Text(initials(state.peerLabel))
                .font(.system(size: 42, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: 128, height: 128)
        .overlay {
            Circle().stroke(.white.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func phaseStatus(_ state: NexusActiveCallState) -> some View {
        HStack(spacing: 7) {
            phaseLabel(state)
            if state.phase == .connected {
                Circle().fill(NexusColor.success).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
        }
        .font(.callout.monospacedDigit())
        .foregroundStyle(.white.opacity(0.78))
        .id(state.phase.rawValue)
        .transition(
            reduceMotion
                ? .opacity
                : .move(edge: .top).combined(with: .opacity)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func phaseLabel(_ state: NexusActiveCallState) -> some View {
        switch state.phase {
        case .ringing:
            Text(state.direction == .incoming ? copy("Входящий звонок", "Incoming call") : copy("Вызов…", "Calling…"))
        case .connecting:
            Text(copy("Соединение…", "Connecting…"))
        case .connected:
            if let connectedAt = state.connectedAt {
                TimelineView(.periodic(from: connectedAt, by: 1)) { context in
                    let value = duration(state.elapsed(at: context.date))
                    Text(value)
                        .contentTransition(
                            reduceMotion ? .identity : .numericText()
                        )
                        .animation(
                            reduceMotion
                                ? nil : .easeOut(duration: 0.14),
                            value: value
                        )
                }
            } else {
                Text(copy("Соединение…", "Connecting…"))
            }
        case .ended:
            Text(CallStatusPresentation.ended(state.endDisposition, locale: locale))
        }
    }

    private func controls(_ state: NexusActiveCallState) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 20) {
                    controlItems(state)
                }
            } else {
                HStack(alignment: .top, spacing: 12) { controlItems(state) }
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(state.phase == .ended)
        .animation(NexusLiquidMotion.morph(reduceMotion: reduceMotion), value: state.phase)
        .animation(NexusLiquidMotion.morph(reduceMotion: reduceMotion), value: state.mediaType)
    }

    @ViewBuilder private func controlItems(_ state: NexusActiveCallState) -> some View {
        if state.phase != .ringing {
            controlButton(
                caption: state.isMuted ? copy("Без звука", "Muted") : copy("Микрофон", "Microphone"),
                title: state.isMuted ? copy("Включить микрофон", "Unmute microphone") : copy("Выключить микрофон", "Mute microphone"),
                systemImage: state.isMuted ? "mic.slash.fill" : "mic.fill",
                selected: state.isMuted, identifier: "active-call-microphone"
            ) { await model.toggleMute() }
            .transition(controlTransition)

            controlButton(
                caption: copy("Динамик", "Speaker"),
                title: state.isSpeakerEnabled ? copy("Выключить динамик", "Turn speaker off") : copy("Включить динамик", "Turn speaker on"),
                systemImage: state.isSpeakerEnabled ? "speaker.wave.3.fill" : "speaker.fill",
                selected: state.isSpeakerEnabled, identifier: "active-call-speaker"
            ) { await model.toggleSpeaker() }
            .transition(controlTransition)

            if state.mediaType == .video {
                controlButton(
                    caption: copy("Камера", "Camera"),
                    title: state.isCameraEnabled ? copy("Выключить камеру", "Turn camera off") : copy("Включить камеру", "Turn camera on"),
                    systemImage: state.isCameraEnabled ? "video.fill" : "video.slash.fill",
                    selected: !state.isCameraEnabled, identifier: "active-call-camera"
                ) { await model.toggleCamera() }
                .transition(controlTransition)
            }
        }
        controlButton(caption: copy("Завершить", "End call"), title: copy("Завершить звонок", "End call"),
                      systemImage: "phone.down.fill", selected: false, destructive: true,
                      identifier: "active-call-end") { await model.end() }
            .transition(controlTransition)
    }

    private func controlButton(
        caption: String, title: String, systemImage: String, selected: Bool,
        destructive: Bool = false, identifier: String,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .medium))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .foregroundStyle(selected && !destructive ? Color.black : Color.white)
                    .frame(width: 58, height: 58)
                    .background(controlColor(selected: selected, destructive: destructive), in: Circle())
                    .overlay { Circle().stroke(.white.opacity(destructive ? 0 : 0.12), lineWidth: 1) }
                Text(caption).font(.caption.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(.white)
        .animation(NexusLiquidMotion.morph(reduceMotion: reduceMotion), value: selected)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func controlColor(selected: Bool, destructive: Bool) -> Color {
        if destructive { return .red }
        if selected { return .white }
        return reduceTransparency ? Color(white: 0.22) : Color.white.opacity(0.16)
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? ru : en
    }

    private var controlTransition: AnyTransition {
        NexusMotion.popTransition(
            reduceMotion: reduceMotion,
            anchor: .bottom
        )
    }

    private func initials(_ value: String) -> String {
        let values = value.split(whereSeparator: { $0.isWhitespace })
        let result = values.prefix(2).compactMap(\.first).map(String.init).joined()
        return result.isEmpty ? "?" : result.uppercased()
    }

    private func duration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

private struct NexusRTCVideoRenderer: UIViewRepresentable {
    let reference: NexusRTCVideoTrackReference
    let mirrored: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.isEnabled = true
        context.coordinator.update(view: view, reference: reference)
        view.transform = mirrored
            ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        context.coordinator.update(view: view, reference: reference)
        view.transform = mirrored
            ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    static func dismantleUIView(
        _ view: RTCMTLVideoView,
        coordinator: Coordinator
    ) {
        coordinator.detach(from: view)
    }

    final class Coordinator {
        private var reference: NexusRTCVideoTrackReference?

        func update(
            view: RTCMTLVideoView,
            reference next: NexusRTCVideoTrackReference
        ) {
            guard reference?.id != next.id else { return }
            reference?.rtcTrack.remove(view)
            reference = next
            next.rtcTrack.add(view)
        }

        func detach(from view: RTCMTLVideoView) {
            reference?.rtcTrack.remove(view)
            reference = nil
        }
    }
}
#endif
