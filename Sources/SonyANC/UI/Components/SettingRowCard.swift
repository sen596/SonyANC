import SwiftUI

/// Uniform card wrapper for settings rows.
public struct SettingRowCard<Content: View>: View {
    public let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        HStack {
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 46)
        .background(SonyTheme.cardBackground)
        .cornerRadius(SonyTheme.cornerRadius)
    }
}

/// Styled headers for settings groups.
public struct HeaderLabel: View {
    public let title: String

    public init(title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .font(.custom("Helvetica Neue", size: 11).weight(.bold))
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }
}

/// Mode selection tab button with active state styling.
public struct ModeTabButton: View {
    public let title: String
    public let isActive: Bool
    public let accentColor: Color?
    public let action: () -> Void

    public init(title: String, isActive: Bool, accentColor: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.isActive = isActive
        self.accentColor = accentColor
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                .foregroundColor(isActive ? .white : .primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isActive ? (accentColor ?? SonyTheme.accentRed) : SonyTheme.cardBackground)
                .cornerRadius(6)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

/// Mode button used in PopoverView.
public struct ModeButton: View {
    public let title: String
    public let isActive: Bool
    public var activeColor: Color = SonyTheme.accentRed
    public let action: () -> Void

    public init(title: String, isActive: Bool, activeColor: Color = SonyTheme.accentRed, action: @escaping () -> Void) {
        self.title = title
        self.isActive = isActive
        self.activeColor = activeColor
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.custom("Helvetica Neue", size: 11).weight(.bold))
                .foregroundColor(isActive ? .white : .primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isActive ? activeColor : Color.primary.opacity(0.06))
                .cornerRadius(8)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

/// Checkbox toggle style with Sony red tint where the entire row (icon + label) is clickable.
public struct CheckboxToggleStyle: ToggleStyle {
    public var tint: Color = SonyTheme.accentRed

    public init(tint: Color = SonyTheme.accentRed) {
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .foregroundColor(configuration.isOn ? tint : .secondary)
                .font(.system(size: 14))
            configuration.label
        }
        .contentShape(Rectangle())
        .onTapGesture {
            configuration.isOn.toggle()
        }
    }
}

/// Geometric silhouette shape of over-ear headphones.
public struct HeadphoneSilhouette: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY - 10)
        path.addArc(center: center, radius: 36, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)

        path.move(to: CGPoint(x: rect.midX - 36, y: rect.midY - 10))
        path.addLine(to: CGPoint(x: rect.midX - 36, y: rect.midY + 15))

        path.move(to: CGPoint(x: rect.midX + 36, y: rect.midY - 10))
        path.addLine(to: CGPoint(x: rect.midX + 36, y: rect.midY + 15))

        let leftCupRect = CGRect(x: rect.midX - 48, y: rect.midY + 10, width: 22, height: 42)
        path.addRoundedRect(in: leftCupRect, cornerSize: CGSize(width: 8, height: 8))

        let rightCupRect = CGRect(x: rect.midX + 26, y: rect.midY + 10, width: 22, height: 42)
        path.addRoundedRect(in: rightCupRect, cornerSize: CGSize(width: 8, height: 8))

        return path
    }
}
