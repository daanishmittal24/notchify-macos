//
//  NotchShape.swift
//  Notchify
//
// Created by Kai Azim on 2023-08-24.
// Original source: https://github.com/MrKai77/DynamicNotchKit
// Modified by Alexander on 2025-05-18.

import SwiftUI

struct NotchShape: Shape {
    private var topCornerRadius: CGFloat
    private var bottomCornerRadius: CGFloat

    init(
        topCornerRadius: CGFloat? = nil,
        bottomCornerRadius: CGFloat? = nil
    ) {
        self.topCornerRadius = topCornerRadius ?? 6
        self.bottomCornerRadius = bottomCornerRadius ?? 14
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get {
            .init(
                topCornerRadius,
                bottomCornerRadius
            )
        }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard !rect.isEmpty else { return Path() }
        let requestedTop = max(0, topCornerRadius)
        let requestedBottom = max(0, bottomCornerRadius)
        let totalRadius = requestedTop + requestedBottom
        guard totalRadius > 0 else { return Path(rect) }

        // Fit both radii to the actual shell during expansion and collapse.
        let scale = min(1, rect.height / totalRadius, rect.width / (2 * totalRadius))
        let top = requestedTop * scale
        let bottom = requestedBottom * scale
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY
        let tangent: CGFloat = 0.55228475
        let topControl = top * tangent
        let bottomControl = bottom * tangent

        var path = Path()
        path.move(to: CGPoint(x: minX, y: minY))
        path.addCurve(to: CGPoint(x: minX + top, y: minY + top),
                      control1: CGPoint(x: minX + topControl, y: minY),
                      control2: CGPoint(x: minX + top, y: minY + top - topControl))
        path.addLine(to: CGPoint(x: minX + top, y: maxY - bottom))
        path.addCurve(to: CGPoint(x: minX + top + bottom, y: maxY),
                      control1: CGPoint(x: minX + top, y: maxY - bottom + bottomControl),
                      control2: CGPoint(x: minX + top + bottom - bottomControl, y: maxY))
        path.addLine(to: CGPoint(x: maxX - top - bottom, y: maxY))
        path.addCurve(to: CGPoint(x: maxX - top, y: maxY - bottom),
                      control1: CGPoint(x: maxX - top - bottom + bottomControl, y: maxY),
                      control2: CGPoint(x: maxX - top, y: maxY - bottom + bottomControl))
        path.addLine(to: CGPoint(x: maxX - top, y: minY + top))
        path.addCurve(to: CGPoint(x: maxX, y: minY),
                      control1: CGPoint(x: maxX - top, y: minY + top - topControl),
                      control2: CGPoint(x: maxX - topControl, y: minY))
        path.closeSubpath()

        return path
    }
}

#Preview {
    NotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
        .frame(width: 200, height: 32)
        .padding(10)
}
