import NexusDesignSystem
import SwiftUI

struct AuthWelcomeView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let signIn: () -> Void
    let register: () -> Void
    private var copy: AuthOnboardingCopy { .init(locale: locale) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    ZStack {
                        Circle().fill(NexusColor.electricBlue.opacity(0.07))
                            .frame(width: 192, height: 192)
                        Circle().stroke(NexusColor.electricBlue.opacity(0.09), lineWidth: 1)
                            .frame(width: 226, height: 226)
                        NexusBrandMark(size: dynamicTypeSize.isAccessibilitySize ? 92 : 116)
                    }
                    .frame(height: dynamicTypeSize.isAccessibilitySize ? 148 : 250)
                    .accessibilityHidden(true)
                    .clipped()

                    Text("Nexus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(copy.welcomeTitle)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(copy.welcomeSubtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 410)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 10) {
                Button(action: signIn) {
                    Text(copy.signIn)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .padding(.horizontal, 16)
                        .background(NexusColor.electricBlue, in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("auth-welcome-sign-in")
                Button(action: register) {
                    NexusLiquidCapsule {
                        Text(copy.register)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .padding(.horizontal, 16)
                    }
                    .contentShape(Capsule())
                }
                .accessibilityIdentifier("auth-welcome-register")
                Text(copy.emailOnly)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .buttonStyle(NexusLiquidPressStyle())
            .frame(maxWidth: 410)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth-welcome")
        .transition(reduceMotion ? .identity : .opacity)
    }
}

struct AuthEmailHelpView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    private var copy: AuthOnboardingCopy { .init(locale: locale) }

    var body: some View {
        ZStack {
            NexusFormBackground()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(copy.helpTitle).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button(action: { dismiss() }) {
                        NexusLiquidCapsule {
                            Text(copy.close).font(.body.weight(.semibold))
                                .padding(.horizontal, 16)
                                .frame(minWidth: NexusControlMetric.iconButton,
                                       minHeight: NexusControlMetric.iconButton)
                        }
                        // Native glass has a smaller visible contour. Keep
                        // the complete header slot as the actual hit region.
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .fixedSize()
                    .accessibilityIdentifier("auth-help-close")
                }
                .padding(20)
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        section("envelope", title: copy.helpCodeTitle, message: copy.helpCode)
                        section("key", title: copy.helpAccessTitle, message: copy.helpAccess)
                        section("lock", title: copy.helpPrivacyTitle, message: copy.helpPrivacy)
                    }
                    .frame(maxWidth: 480, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth-help")
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func section(_ symbol: String, title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(message).font(.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
