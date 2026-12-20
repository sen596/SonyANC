import AppKit
import SwiftUI

/// Shared app metadata and external links for SonyANC.
enum AppLinks {
    static let repoURL = URL(string: "https://github.com/sen596/WH-1000XM4")!
    static let kofiURL = URL(string: "https://ko-fi.com/sen_596")!
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
}

/// Compact circular info button opening a clean popover with repo, support, and disclaimer details.
struct AppInfoButton: View {
    var circleSize: CGFloat = 32
    var iconSize: CGFloat = 12
    var cornerRadius: CGFloat? = nil // nil = Circle

    @State private var showingInfo = false

    var body: some View {
        Button(action: {
            showingInfo.toggle()
        }) {
            ZStack {
                if let radius = cornerRadius {
                    RoundedRectangle(cornerRadius: radius)
                        .fill(Color.primary.opacity(0.05))
                        .frame(width: circleSize, height: circleSize)
                } else {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: circleSize, height: circleSize)
                }

                Image(systemName: "info.circle")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundColor(.secondary)
            }
        }
        .buttonStyle(PlainButtonStyle())
        .help("About SonyANC")
        .popover(isPresented: $showingInfo, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("SonyANC")
                        .font(.custom("Helvetica Neue", size: 12.5).weight(.bold))
                        .foregroundColor(.primary)
                    Text("v\(AppLinks.version)")
                        .font(.custom("Helvetica Neue", size: 10).weight(.medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("by sen_596")
                        .font(.custom("Helvetica Neue", size: 9.5).weight(.medium))
                        .foregroundColor(.secondary)
                }

                Divider()
                    .opacity(0.5)

                VStack(spacing: 6) {
                    Button(action: {
                        NSWorkspace.shared.open(AppLinks.repoURL)
                        showingInfo = false
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(SonyTheme.accentRed)
                            Text("GitHub Repository")
                                .font(.custom("Helvetica Neue", size: 11).weight(.semibold))
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(Color.primary.opacity(0.05))
                        .cornerRadius(6)
                    }
                    .buttonStyle(PlainButtonStyle())

                    Button(action: {
                        NSWorkspace.shared.open(AppLinks.kofiURL)
                        showingInfo = false
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "cup.and.saucer.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(SonyTheme.accentRed)
                            Text("Buy Me a Coffee")
                                .font(.custom("Helvetica Neue", size: 11).weight(.semibold))
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(SonyTheme.accentRed.opacity(0.10))
                        .cornerRadius(6)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(12)
            .frame(width: 240)
        }
    }
}
