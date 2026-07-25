# Accessibility report

Snapshot: 2026-07-19.

## Status

`ACCESSIBILITY_REVIEW_REQUIRED`.

Static code and slice reports show accessibility work, but a complete VoiceOver/Dynamic Type/Reduce Motion/contrast/RTL device audit has not been executed for all 49 states.

## Implemented evidence

- Shared and feature controls use explicit labels, hints, values and selected traits in chat list, contacts/communities, stories, bot views, gifts, settings and calls.
- Decorative overlays are marked accessibility-hidden or noninteractive where identified.
- Contacts/profile/community/settings/gifts/bot/composer slices include 44 pt-or-larger target rules.
- Reduce Motion gates are present for story, community/profile, bot, gift, settings and composer transitions.
- Dynamic Type environment handling exists on high-density profile/community surfaces.
- Complex story/composer interactions expose named accessibility actions rather than requiring gesture-only operation.
- The app-owned `PrivacyInfo.xcprivacy` exists; privacy manifest presence is separate from accessibility acceptance.

## Open audit items

- Full VoiceOver reading/focus order after every navigation, sheet and context menu.
- Dynamic Type layout at all accessibility sizes, including chat bubbles, composer, settings hero and bottom bar.
- Reduce Transparency and Increase Contrast fallback for Liquid Glass.
- Differentiate Without Color for unread/story/delivery/reaction states.
- Voice Control and Switch Control activation of menus, recording and media controls.
- Bold Text, RTL, English/Russian localization expansion and keyboard navigation where applicable.
- Text selection, rich content, waveform scrub, video controls and context-menu custom actions.
- Automated accessibility audits and snapshot coverage for loading/empty/error/disabled states.

No screen has an accessibility `PASS` in this snapshot.
