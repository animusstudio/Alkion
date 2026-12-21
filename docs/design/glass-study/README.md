# Alkion glass study

2026-12-18 · Design study · **Deferred.** The owner looked at it on 2026-12-18 and chose neither the
glass layer nor the solid floating pill: the tab bar stays docked and content stays flat, until a
deeper UI study. Nothing here is adopted; the page is kept as a starting point for that study.

Open [index.html](index.html) in Brave or another Chromium browser. It needs no
installation or network. Other browsers show plain frost in place of the Liquid
and Dither styles, and the page says so.

Three phones show the same screen with three treatments of the floating layer:

1. **Today's app**: the docked, opaque tab bar and flat content.
2. **Solid floating pill**: the pill shape with an opaque fill and no blur.
3. **Glass floating layer**: borderless glass on the pill, the workout header,
   the log bar, the open set, sheets and toasts, and on content cards when
   **Content groups** is set to Cards.

The phones scroll together. The controls change the screen, the content groups,
the glass style (Frost, Liquid, Dither glass), the background and the theme.
A URL can preset a state, for example
`index.html?screen=workout&glass=dither&cards=glass&bg=ascii&scroll=180`.

This is a **web sketch**, not the Flutter app or an Android capture, and every
value in it is synthetic. It says nothing about cost on a phone: the app has no
blur or shader today, so glass needs a device prototype before any decision.
The Live workout screen also previews the layout of the
[live workout usability plan](../../plans/2026-12-18-live-workout-usability.md).
The fonts come from the [earlier proposal](../ui-refactor-proposal/README.md).
