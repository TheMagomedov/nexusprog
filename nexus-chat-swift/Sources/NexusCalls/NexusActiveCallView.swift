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
                    .transition(.opacity)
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
        .onChange(of: model.state?.phase) { _, phase in
            if phase == .ended { dismiss() }
        }
        .task {
            if model.state?.phase == .ended { dismiss() }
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

            VStack(spacing: 18) {
                VStack(spacing: 8) {
                    Text(state.peerLabel)
                        .font(.system(size: 29, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    phaseLabel(state)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                        .id(state.phase.rawValue)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .top).combined(with: .opacity)
                        )
                }
                .padding(.top, 42)
                .padding(.horizontal, 28)

                Spacer()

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
                        .accessibilityLabel("Предпросмотр вашей камеры")
                }

                controls(state)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 34)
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
    }

    @ViewBuilder
    private func mediaBackground(_ state: NexusActiveCallState) -> some View {
        if state.mediaType == .video,
           let remote = videoTracks.remoteTrack,
           RTCMTLVideoView.isMetalAvailable()
        {
            NexusRTCVideoRenderer(reference: remote, mirrored: false)
                .ignoresSafeArea()
                .accessibilityLabel("Видео собеседника")
        } else {
            VStack(spacing: 20) {
                Group {
                    if !reduceMotion, state.phase == .ringing {
                        PhaseAnimator([false, true]) { emphasized in
                            peerAvatar(state)
                                .scaleEffect(emphasized ? 1.035 : 1)
                                .opacity(emphasized ? 1 : 0.92)
                        } animation: { _ in
                            .easeInOut(duration: 0.9)
                        }
                    } else {
                        peerAvatar(state)
                    }
                }
                Text(state.mediaType == .video ? "Ожидаем видео" : "Аудиозвонок")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .accessibilityElement(children: .combine)
        }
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
    private func phaseLabel(_ state: NexusActiveCallState) -> some View {
        switch state.phase {
        case .ringing:
            Text(state.direction == .incoming ? "Входящий звонок" : "Вызов…")
        case .connecting:
            Text("Соединение…")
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
                Text("Соединение…")
            }
        case .ended:
            Text("Звонок завершён")
        }
    }

    private func controls(_ state: NexusActiveCallState) -> some View {
        HStack(spacing: 16) {
            if state.phase != .ringing {
                controlButton(
                    title: state.isMuted ? "Включить микрофон" : "Выключить микрофон",
                    systemImage: state.isMuted ? "mic.slash.fill" : "mic.fill",
                    selected: state.isMuted
                ) {
                    await model.toggleMute()
                }
                .transition(controlTransition)

                controlButton(
                    title: state.isSpeakerEnabled ? "Выключить динамик" : "Включить динамик",
                    systemImage: state.isSpeakerEnabled ? "speaker.wave.3.fill" : "speaker.fill",
                    selected: state.isSpeakerEnabled
                ) {
                    await model.toggleSpeaker()
                }
                .transition(controlTransition)

                if state.mediaType == .video {
                    controlButton(
                        title: state.isCameraEnabled ? "Выключить камеру" : "Включить камеру",
                        systemImage: state.isCameraEnabled ? "video.fill" : "video.slash.fill",
                        selected: !state.isCameraEnabled
                    ) {
                        await model.toggleCamera()
                    }
                    .transition(controlTransition)
                }
            }

            controlButton(
                title: "Завершить звонок",
                systemImage: "phone.down.fill",
                selected: true,
                destructive: true
            ) {
                await model.end()
            }
            .transition(controlTransition)
        }
        .frame(maxWidth: .infinity)
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: state.phase
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: state.mediaType
        )
    }

    private func controlButton(
        title: String,
        systemImage: String,
        selected: Bool,
        destructive: Bool = false,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 21, weight: .semibold))
                .contentTransition(
                    reduceMotion ? .identity : .symbolEffect(.replace)
                )
                .frame(width: 58, height: 58)
                .background(
                    destructive ? Color.red : Color.white.opacity(selected ? 0.28 : 0.16),
                    in: Circle()
                )
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(.white)
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: selected
        )
        .animation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion),
            value: systemImage
        )
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var controlTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .scale(scale: 0.82, anchor: .bottom).combined(with: .opacity)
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
