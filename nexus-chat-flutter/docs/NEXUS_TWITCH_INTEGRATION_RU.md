# Nexus Twitch: production contract

Клиент использует только официальный Twitch Embed. В реализации отсутствуют
извлечение media playlist, собственный `AVPlayer`, блокировка рекламы и client
secret Twitch.

## Backend metadata

`POST /integrations/twitch/resolve`

```json
{
  "reference": {
    "kind": "liveChannel | video | clip",
    "identifier": "...",
    "canonical_url": "https://www.twitch.tv/...",
    "original_url": "https://..."
  }
}
```

Backend повторно валидирует reference, вызывает официальный Helix API,
санитизирует строки/HTTPS URLs и возвращает `metadata`. App access token Twitch
и client secret не возвращаются. Token refresh и rate-limit cache принадлежат
backend; при временной ошибке он может вернуть `stale: true`.

`GET /integrations/twitch/channels/{login}/status` возвращает `live` и
`started_at`. Этот status дополняет, но не заменяет события официального
плеера.

## Embed host

В production необходимо развернуть
`docs/twitch_embed_wrapper.html` по адресу
`https://<TWITCH_EMBED_PARENT>/twitch/embed` и передать:

```text
--dart-define=TWITCH_EMBED_PARENT=embed.<owned-nexus-domain>
--dart-define=TWITCH_EMBED_ORIGIN=https://embed.<owned-nexus-domain>
```

Edge заменяет `{{CSP_NONCE}}` уникальным nonce и выставляет CSP HTTP header.
Host должен принадлежать Nexus, быть указан в Twitch `parent` и не принимать
произвольный iframe URL.

## PiP

`WKWebViewConfiguration` разрешает inline playback и WebKit PiP. Cross-origin
Twitch media element не доступен Nexus через публичный WebKit API, поэтому
programmatic PiP считается недоступным, пока официальный embed явно не
подтвердит capability. Пользователь может использовать системный control
официального player. В противном случае показывается только честно обозначенный
mini-player внутри Nexus; он не является system PiP.

## Visual и first-frame contract

- Card cover получает уникальный per-message Hero tag, поэтому одинаковые
  Twitch-ссылки в одной ленте не конфликтуют.
- `PLAY` означает начало unpause/buffering и не снимает cover.
- Cover исчезает только после официального `Twitch.Player.PLAYING`; для Clip,
  у которого нет interactive Player API, — после загрузки документированного
  Twitch iframe.
- При переносе retained `WKWebView` между контейнерами cover остаётся ещё на
  один frame, поэтому нет белого/чёрного кадра.
- Reduce Motion заменяет геометрический переход быстрым state handoff.
- Buffering, offline, ended, authentication и network failure имеют разные
  состояния; Retry перезагружает wrapper в том же `WKWebView` и не запускает
  playback без нового действия пользователя.

## Fullscreen → mini

Хореография повторяет логику `156.mp4`: описание и header исчезают раньше,
player движется к общей destination geometry, а чат проявляется под ним.
Viewer и persistent overlay используют один расчёт Safe Area, keyboard inset и
нижнего chrome, поэтому при handoff нет скачка. Mini поддерживает четыре snap
зоны, velocity-aware partial stash, Restore/Close и VoiceOver actions.

Официальный interactive Twitch Embed требует минимум 400 × 300. Поэтому:

- на достаточно широком iPad/window mini использует живой retained embed
  размером не меньше 400 × 300;
- на iPhone компактное окно 150/190 pt является metadata preview и playback
  ставится на паузу;
- продолжение видео поверх других приложений доступно только через реальный
  system PiP, показанный самим официальным player при фактической поддержке.

Клиент не масштабирует и не обрезает iframe ради имитации компактного PiP.
Основание: [Twitch Embedded Experiences Requirements](https://dev.twitch.tv/docs/embed/)
и [Video & Clips](https://dev.twitch.tv/docs/embed/video-and-clips/).
