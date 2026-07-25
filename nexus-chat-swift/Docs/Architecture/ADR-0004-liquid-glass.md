# ADR-0004: System-first Liquid Glass control layer

Status: Accepted  
Date: 2026-07-15

## Decision

Nexus Liquid Black separates content and controls. Messages, chat rows, media,
documents and settings rows are flat content. Navigation, tabs, search,
composer, menus, sheets, playback controls and primary actions form the control
layer.

On iOS 26+, standard SwiftUI/UIKit navigation and controls receive system
Liquid Glass. Custom controls use `glassEffect`, glass button styles and a small
number of `GlassEffectContainer`s. On earlier approved releases, the same
geometry uses system material, controlled borders and opaque accessibility
fallbacks. No glass-on-glass, repeated glass rows, permanent neon glow, or
custom backgrounds that fight system bars/scroll-edge effects.

Every custom surface reacts to Reduce Transparency/Increase Contrast; every
morph has Reduce Motion behavior. Rendering instrumentation enforces an
on-screen glass budget.

