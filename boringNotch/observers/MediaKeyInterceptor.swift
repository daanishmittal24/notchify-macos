//
//  MediaKeyInterceptor.swift
//  boringNotch
//
//  Created by JeanLouis on 21/08/2025.

import Foundation
import AppKit
import os.log
import ApplicationServices
import IOKit
import Defaults

private let kSystemDefinedEventType = CGEventType(rawValue: 14)!

final class MediaKeyInterceptor {
    static let shared = MediaKeyInterceptor()

    private enum NXKeyType: Int { case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }

    private var eventTap: CFMachPort? = nil
    private var runLoopSource: CFRunLoopSource? = nil
    private let volumeStep: Float = 1.0 / 16.0
    private let brightnessStep: Float = 1.0 / 16.0

    private init() {}

    enum Status {
        case off, ready, needsAccessibility, needsInputMonitoring, unavailable
    }

    func requestAccessibilityAuthorization() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func start() -> Status {
        guard AXIsProcessTrusted() else {
            stop()
            return .needsAccessibility
        }
        if let eventTap {
            if !CGEvent.tapIsEnabled(tap: eventTap) {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return .ready
        }

        let mask = CGEventMask(1) << kSystemDefinedEventType.rawValue
        let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
                switch type {
                case .tapDisabledByTimeout, .tapDisabledByUserInput:
                    if let tap = interceptor.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                case kSystemDefinedEventType:
                    return interceptor.handleSystemDefined(event: event)
                default:
                    return Unmanaged.passUnretained(event)
                }
            },
            userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        )
        guard let tap, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            return CGPreflightListenEventAccess() ? .unavailable : .needsInputMonitoring
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return .ready
    }

    func stop() {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        runLoopSource = nil
        eventTap = nil
    }

    private func handleSystemDefined(event cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        guard let nsEvent = NSEvent(cgEvent: cgEvent), nsEvent.type == .systemDefined, nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(cgEvent)
        }
        let data1 = nsEvent.data1
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let keyFlags = (data1 & 0x0000_FFFF)
        let stateByte = (keyFlags & 0xFF00) >> 8
        // 0xA = key down, 0xB = key up for media (systemDefined subtype 8) events.
        // Only handle the key-down event to avoid duplicate handling.
        let isKeyDown = (stateByte == 0xA)

        guard isKeyDown else { return Unmanaged.passUnretained(cgEvent) }
        guard let nx = NXKeyType(rawValue: keyCode) else {
                return Unmanaged.passUnretained(cgEvent)
            }
        // Inspect modifier flags to support option/shift/command behaviors
        let flags = nsEvent.modifierFlags
        let optionDown = flags.contains(.option)
        let shiftDown = flags.contains(.shift)
        let commandDown = flags.contains(.command)

        // Read configured action for Option alone presses
        let optionAction = Defaults[.optionKeyAction]

        // Determine step multiplier: Option+Shift -> quarter step (1/64)
        let stepDivisor: Float = (optionDown && shiftDown) ? 4.0 : 1.0

        switch nx {
        case .soundUp:
            // Option + media: either show settings, show HUD only, or do nothing
            if optionDown && !shiftDown {
                switch optionAction {
                case .openSettings:
                    openSystemSettings(for: nx)
                    return nil
                case .showHUD:
                    Task { @MainActor in
                        let v = VolumeManager.shared.rawVolume
                        BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .volume, value: CGFloat(v))
                    }
                    return nil
                case .none:
                    return nil
                }
            }

            // Use the high-level API which also shows the HUD immediately with the target value
            Task { @MainActor in
                VolumeManager.shared.increase(stepDivisor: stepDivisor)
            }
            return nil
        case .soundDown:
            if optionDown && !shiftDown {
                switch optionAction {
                case .openSettings:
                    openSystemSettings(for: nx)
                    return nil
                case .showHUD:
                    Task { @MainActor in
                        let v = VolumeManager.shared.rawVolume
                        BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .volume, value: CGFloat(v))
                    }
                    return nil
                case .none:
                    return nil
                }
            }

            Task { @MainActor in
                VolumeManager.shared.decrease(stepDivisor: stepDivisor)
            }
            return nil
        case .mute:
            if optionDown && !shiftDown {
                switch optionAction {
                case .openSettings:
                    openSystemSettings(for: nx)
                    return nil
                case .showHUD:
                    Task { @MainActor in
                        let v = VolumeManager.shared.rawVolume
                        BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .volume, value: CGFloat(v))
                    }
                    return nil
                case .none:
                    return nil
                }
            }

            Task { @MainActor in
                VolumeManager.shared.toggleMuteAction()
            }
            return nil
        case .brightnessUp:
            if optionDown && !shiftDown {
               if optionDown && !shiftDown {
                    switch optionAction {
                    case .openSettings:
                        if commandDown {
                            openKeyboardSettings()

                        } else {
                            openSystemSettings(for: nx)
                        }
                        return nil
                    case .showHUD:
                        if commandDown {
                            Task { @MainActor in
                                let v = KeyboardBacklightManager.shared.rawBrightness
                                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .backlight, value: CGFloat(v))
                            }
                        } else {
                            Task { @MainActor in
                                let v = BrightnessManager.shared.rawBrightness
                                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .brightness, value: CGFloat(v))
                            }
                        }
                        return nil
                    case .none:
                        return nil
                    }
                }
            }

        let delta = brightnessStep / stepDivisor
        if commandDown {
            Task { @MainActor in
                KeyboardBacklightManager.shared.setRelative(delta: delta)
            }
        } else {
            Task { @MainActor in
                BrightnessManager.shared.setRelative(delta: delta)
            }
        }
        return nil

        case .brightnessDown:
            if optionDown && !shiftDown {
               if optionDown && !shiftDown {
                    switch optionAction {
                    case .openSettings:
                        if commandDown {
                            openKeyboardSettings()

                        } else {
                            openSystemSettings(for: nx)
                        }
                        return nil
                    case .showHUD:
                        if commandDown {
                            Task { @MainActor in
                                let v = KeyboardBacklightManager.shared.rawBrightness
                                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .backlight, value: CGFloat(v))
                            }
                        } else {
                            Task { @MainActor in
                                let v = BrightnessManager.shared.rawBrightness
                                BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .brightness, value: CGFloat(v))
                            }
                        }
                        return nil
                    case .none:
                        return nil
                    }
                }
            }

            let delta = -(brightnessStep / stepDivisor)
            if commandDown {
                Task { @MainActor in
                    KeyboardBacklightManager.shared.setRelative(delta: delta)
                }
            } else {
                Task { @MainActor in
                    BrightnessManager.shared.setRelative(delta: delta)
                }
            }
            return nil
        }
    }

    private func openSystemSettings(for key: NXKeyType) {
        var urlString: String?
        switch key {
        case .soundUp, .soundDown, .mute:
            urlString = "x-apple.systempreferences:com.apple.preference.sound"
        case .brightnessUp, .brightnessDown:
            // Apple opens Displays for brightness keys
            urlString = "x-apple.systempreferences:com.apple.preference.displays"
        }

        guard let s = urlString, let url = URL(string: s) else { return }
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }

    private func openKeyboardSettings() {
        let urlString = "x-apple.systempreferences:com.apple.preference.keyboard"
        guard let url = URL(string: urlString) else { return }
        DispatchQueue.main.async {
            NSWorkspace.shared.open(url)
        }
    }

}
