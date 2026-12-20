import SwiftUI

/// Pixel-aligned discrete ambient sound slider supporting Sony's 1...20 unit scale.
/// Features 20 vertical unit ticks, a floating red level badge, and major scale labels (1, 10, 20).
public struct DiscreteAmbientSlider: View {
    @Binding public var value: Int // 1...20
    public var darkRedDetail: Color = SonyTheme.accentRed
    public var onEditingChanged: (Int, Bool) -> Void

    private let sidePadding: CGFloat = 10

    public init(
        value: Binding<Int>,
        darkRedDetail: Color = SonyTheme.accentRed,
        onEditingChanged: @escaping (Int, Bool) -> Void
    ) {
        self._value = value
        self.darkRedDetail = darkRedDetail
        self.onEditingChanged = onEditingChanged
    }

    private var safeValue: Int {
        max(1, min(20, value))
    }

    public var body: some View {
        VStack(spacing: 2) {
            // 1. Floating Red Level Number
            GeometryReader { geo in
                let width = geo.size.width
                let usableWidth = max(1, width - (2 * sidePadding))
                let currentX = sidePadding + (CGFloat(safeValue - 1) / 19.0) * usableWidth

                Text("\(safeValue)")
                    .font(.custom("Helvetica Neue", size: 12).weight(.bold))
                    .foregroundColor(darkRedDetail)
                    .position(x: currentX, y: 8)
            }
            .frame(height: 16)

            // 2. Slider Track, Ticks, and Red Thumb Handle
            GeometryReader { geo in
                let width = geo.size.width
                let height = geo.size.height
                let usableWidth = max(1, width - (2 * sidePadding))

                ZStack(alignment: .center) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: usableWidth, height: 3)
                        .position(x: width / 2, y: height / 2)

                    ForEach(1...20, id: \.self) { unit in
                        let tickX = sidePadding + (CGFloat(unit - 1) / 19.0) * usableWidth
                        let isMajor = (unit == 1 || unit == 10 || unit == 20)

                        Rectangle()
                            .fill(isMajor ? Color.primary.opacity(0.45) : Color.primary.opacity(0.16))
                            .frame(width: isMajor ? 1.5 : 1.0, height: isMajor ? 14 : 8)
                            .position(x: tickX, y: height / 2)
                    }

                    let thumbX = sidePadding + (CGFloat(safeValue - 1) / 19.0) * usableWidth
                    Circle()
                        .fill(darkRedDetail)
                        .frame(width: 14, height: 14)
                        .shadow(color: darkRedDetail.opacity(0.4), radius: 3)
                        .position(x: thumbX, y: height / 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let clampedX = max(sidePadding, min(max(sidePadding, width - sidePadding), gesture.location.x))
                            let pct = (clampedX - sidePadding) / usableWidth
                            let rawVal = 1 + Int(round(pct * 19.0))
                            let clampedVal = max(1, min(20, rawVal))
                            if clampedVal != value {
                                value = clampedVal
                                onEditingChanged(clampedVal, true)
                            }
                        }
                        .onEnded { gesture in
                            let clampedX = max(sidePadding, min(max(sidePadding, width - sidePadding), gesture.location.x))
                            let pct = (clampedX - sidePadding) / usableWidth
                            let rawVal = 1 + Int(round(pct * 19.0))
                            let clampedVal = max(1, min(20, rawVal))
                            value = clampedVal
                            onEditingChanged(clampedVal, false)
                        }
                )
            }
            .frame(height: 20)

            // 3. Axis Labels (1, 10, 20)
            GeometryReader { geo in
                let width = geo.size.width
                let usableWidth = max(1, width - (2 * sidePadding))
                let x1 = sidePadding
                let x10 = sidePadding + (9.0 / 19.0) * usableWidth
                let x20 = sidePadding + usableWidth

                ZStack {
                    Text("1")
                        .font(.custom("Helvetica Neue", size: 9.5).weight(.bold))
                        .foregroundColor(.secondary)
                        .position(x: x1, y: 6)

                    Text("10")
                        .font(.custom("Helvetica Neue", size: 9.5).weight(.bold))
                        .foregroundColor(.secondary)
                        .position(x: x10, y: 6)

                    Text("20")
                        .font(.custom("Helvetica Neue", size: 9.5).weight(.bold))
                        .foregroundColor(.secondary)
                        .position(x: x20, y: 6)
                }
            }
            .frame(height: 14)
        }
    }
}
