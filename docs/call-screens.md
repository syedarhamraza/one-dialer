# Call screen presentation

Incoming, dialing, connected, held, conference, private, and ended calls share a
backdrop: `CallBackdrop` draws the background chosen for the call (see
[Backgrounds](#backgrounds)) under fades at the top and bottom, which ease to an
even dim while the keypad is open. The system wallpaper is not used: `InCallTheme` is an opaque black window
and Flutter runs opaque. (Showing the wallpaper behind a translucent window, blurred
by the compositor, was tried and removed: over the home screen vivo's open
animation showed the home screen or black through the window before the
wallpaper.)

The layout follows ColorOS 17. For a contact with a photo, the name, number and
status sit at the top on the left with the photo in a plain circle on the right
(no ring or ripple). Everyone else gets them centred, with no circle. The controls follow ColorOS 17: each is milky over the
already-blurred backdrop (no live blur of its own: a per-control `BackdropFilter`
looked the same but re-read the backdrop for every key on every frame), with a brighter glow right on the border and a wider soft
haze inside it (both least along the top, never reaching the centre), a 3D lip along the top edge and a fainter one
along the bottom (`CallBody`). The End
pill is a tomato red (`endRed`) lit from below like the other buttons: a shade
deeper at the top, lighter toward the bottom, with a glow rising from its bottom
edge (`solidBody` + `solidGlow`, shared with Decline, Answer and the Answer flight). Labels are a soft
grey-white, 6 px under each circle. Mute always shows the slashed mic. Their motion comes from
`liquid_glass_widgets` (initialised in `inCallMain` only): each sits in a
`GlassButton.custom` with `GlassButtonStyle.transparent`, which gives the
package's squeeze, stretch and glow without a glass surface. Frosted and
refractive glass bodies were tried and dropped; if they come back, note that
premium glass paints nothing once a layer holds more than 16 shapes
(`LiquidGlassBlendGroup.maxShapesPerLayer`), and mid-morph the panel holds 18
controls. The main app's floating
chrome stays OneSpend's, without glass.

`InCallScreen` subscribes to the existing Telecom snapshot stream. Presentation
is split across four files:

- `call_screen_widgets.dart`: the caller header, status line and held-call chip.
- `call_controls.dart`: solid action circles (`CallBody`) on the package's `GlassButton` press feel, the audio sheet, and
  `PressScale`.
- `call_control_panel.dart`: the control/keypad morph, DTMF, and the fixed
  bottom row.
- `incoming_controls.dart`: the draggable Answer and Decline balls and the message pill.

## Backgrounds

Settings › Call settings › Call background and each contact's page open the same page
(`CallBackgroundScreen`): three cards, Gradient, Contact photo and Your photo, and the one in
the middle is the choice. Until a photo is picked, Your photo shows the made-up caller's. A contact's page has a card before them, Same as all calls, which saves
nothing of their own. Nothing is saved until Apply. A tap on the middle card opens Preview, as does
the button in its top right corner, which is among the others where it would cover the caller
(`_cornerFits`: a foldable's inside, a short window). The editor's icons (`EditorGlyph`, also on Move
and scale) are our own: solid white over a dimmer layer, about half as wide as their button. A
picked photo fills its button, then draws in as a white ring forms, with ColorOS's own timing
(`PickRing`); a picked colour or style keeps its size and the ring grows around it, green in Effects.

- **What is saved** (`CallBackground`, one string per contact id or `all` in `DialerPrefs`):
  `gradient:<pattern>,<colour>`, `contact:<blur>,<style>` or `photo:<file>,<blur>,<style>[,<framing>]`,
  a photo's with `,<button colour>` last unless it's Main.
  `parse` also reads what older versions saved, so an update or an old backup keeps every choice:
  `color:<argb>` is Aurora in that exact colour, `auto:` Aurora in Auto, and Blur & dim
  (`contact:soft`, `soft:<file>`) blur step 4.
- **What a call shows** (`callLook`): the contact's own choice, else the one for all calls, else
  Aurora in Auto. Auto takes the caller's own colour, from their photo or else their avatar, with a
  second one from the photo only if it's a neighbour, so it stays in one family as the named colours do and
  also stands in for a photo that is missing or can't be read.
- **Answer buttons**: Buttons on all calls' page is Settings › Answer buttons. On a contact's page
  it's theirs alone (`answer_style_<contact id>`), kept only while it differs from all calls', and
  gone with Same as all calls. A call takes it before its background is ready (`CallBackgrounds.answerStyle`)
  and never later, so the buttons can't change under a finger.
- **Button colour** (`ButtonTint`, for photos at full call screen effects, in Effects and under the
  buttons in Preview's On call):
  Main is the colour most of the photo has, Vivid the one that stands out the most (a red jumper
  under a pale sky), Blend what's behind the buttons and Clear plain grey glass. `PhotoMood` measures
  all four at once, so changing it draws no picture again.
- **Gradients** (`call_gradients.dart`): Aurora, Bloom and Haze in 17 colours or Auto, ported from
  the design's own script. They are still pictures.
- **Pictures** (`CallPictures`): each gradient, photo, blur and frosted copy is painted into an
  image once, a photo decoded no larger than the screen, and frames only draw those images. No
  blur, filter or gradient runs per frame. How dark the fades are over a photo is measured from it
  (`PhotoMood`), so white text reads on any photo; `test/call_contrast_test.dart` measures every
  word and icon over every gradient, style and blur step.
- **On a call** (`CallBackgrounds.prepare`): the call screen's engine reads the choice afresh for
  each call after an idle phone, so a change shows on the next one. A ringing call waits at most
  300 ms (`patience`) for its background; past that Auto shows and the real one fades in. Once the
  call is over and the screen hidden, the engine lets every picture go but the last gradient (`rest`).
- **Files**: the framed photo is `files/call_bg/<contact id or all>-<millis>.jpg`. The whole photo
  behind it, at most about 8 MP, has the same name in `files/call_bg_full/`, so Resize can zoom back
  out. Android's cloud backup leaves that folder out (25 MB for the whole app); our own backup takes
  as many of them as fit in its 64 MB. A photo from before originals were kept opens as it was cut.
- **Cards and preview** (`call_sample.dart`, `CallPreviewScreen`): the real `CallBackdrop` and
  `CallSession` with a made-up call (`CallSample`), untouchable, so they can't drift from a real call
  or reach one. `test/call_background_screen_test.dart` fails if anything in them calls Android. They
  are as big as on a call whatever Settings › Display size says, since the call screen's engine never
  reads it (`DesignWidth.asOnCall`, `CallMiniature`). Preview grows out of its card and shrinks back
  (`CardPageRoute`), drawn from one snapshot of the call while it moves. Its buttons are the app's
  header glass, which slides off the top instead of fading, over a dark shade that goes with it.
- **Reports**: `reportFailure` with a fixed name (`call_bg_*`, `photo_*`, `call_preview`,
  `settings_restore`) and a cause in our own words, never the error's text: files are named after
  contact ids. The kind, pattern, colour, blur, style, answer buttons and effects level go along as
  keys, and `call_open_background_ready` in the slow incoming call trace says when it was ready.

## Telecom fields

`CallManager.serialize` adds four fields:

- `formattedNumber` and `location`, from `NumberDisplay.kt`, which uses
  libphonenumber. It only ever adds spacing, the number's own country's way: `0300…`
  stays local and `+92…` stays international, and short codes, USSD and local numbers of
  an unknown country stay as they came (`formattedNumber` is null). The location is the
  caller's country, for every number (domestic too), since ColorOS shows a place for
  every caller.
- `disconnectCode` and `disconnectLabel`, from `DisconnectCause`.

Every screen shows a number through `shownNumber` (`lib/core/contacts/shown_number.dart`):
the form its contact was saved in, else the form it came in, spaced. Call-log and contact
rows arrive already spaced (`formatted`), so nothing is formatted while scrolling. Call,
copy, match and block with the raw number.

`name` is the saved contact's, else the name the network sent (CNAP). `NetworkNames.kt`
keeps the latest network name per number, so every Recents row, the keypad and the
missed-call notification show it (`networkName` on each call-log row, `callerText` in Dart).
Restricted names, hidden numbers and vault contacts are never kept.

When the last call is removed, its final snapshot stays in `snapshot()` for 2 s
(`isShowingCalls`). This keeps `InCallActivity` open long enough to show "Line
busy · 01:12", "Call declined" and similar before it finishes. The duration
freezes when the call ends. City and carrier lookup are not available: Android's
number geocoder isn't public API.

## Incoming

ColorOS 17 style: Decline (left) and Answer (right) each slide straight up to
act, with a "Decline with SMS" pill underneath. They're finished like
the connected screen: the balls take the End pill's look (the shared bottom-lit
`solidBody`/`solidGlow` finish, a glow that brightens as the drag arms) in End's red
and `answerGreen`, and the pill is a frosted `CallBody` with the same glass
press. The 2-button motion below was measured per frame off a 120 fps ColorOS 17 recording
(`Images/call_animation.mp4`, local only). While one is dragged,
the other button and the pill fade out in a straight line with the ball's height, gone at 75% of
its travel; the other ball also blurs as it goes (up to 8 px, not with call screen effects reduced).

- Release at least `threshold` (96 px) up to act. The ball moves only vertically (sideways is ignored), up to 2.08 diameters, and glows as it arms.
- The 2-button ball eases after the finger (an exponential follow, 30 ms time constant, on a `Ticker`), so it starts softly and glides into the top of its travel. The finger's position, not the trailing ball's, decides whether a release acts. Reduced motion and the 1-button ball follow the finger directly.
- Touching a ball grows it to 111.5% in 120 ms (the 1-button ball to 108%); it settles back on release. Taps never act.
- **Answer → End**: an Answer ball released short of the top
  glides on up to it (170 ms,
  ease-out) and waits there until Telecom connects. Then the session flies it into the End pill
  in 800 ms on three springs: down on stiffness 142 at damping ratio 0.75 (82% of the way at
  200 ms, 3% past the pill at 400 ms, then easing back), across on a critically damped 90 (57% at
  200 ms, no overshoot, so it curves in from above), and circle to pill on a critically damped 290
  (done by about 280 ms). Its green fades out over the first 80 ms and End's red fades in from
  50 ms (half at 110 ms, solid at 330 ms; two stacked layers, not a colour tween, so around
  70 ms the ball is almost see-through), while the
  handset tips over 135° in the first 320 ms. The 1-button ball keeps the glass package's bouncy
  spring over 900 ms (1.1 s swiped up), going straight and softly overshooting its size and place,
  green for the first 14% and red by 43%. The ball wears the End
  pill's finish the whole way (the shared `solidBody`/`solidGlow`, squircle shape), and the
  connected controls fade in over 150 ms as it flies. The real pill stays hidden until it lands.
  If the call never connects, the ball is dropped after 4 s. Answering from the notification, or
  with reduced motion on, skips the flight.
- Anything shorter springs back on `GlassSpring.snappy`, carrying a third of the fling, wobbling at most 8% past rest (never through to the other side). Downward drags give only 16 px.
- Taps never answer or decline.
- A haptic fires when you cross a threshold.
- A cancelled pointer resets the offset before release handling runs.
- While idle, a dash above each button drifts up and fades (staggered). These loops stop while dragging and under reduced motion. Because
  they loop, widget tests pump fixed durations instead of `pumpAndSettle` while
  ringing (or use reduced motion).
- Screen readers activate Answer and Decline directly.
- **1 button** (Settings › Answer buttons, `DialerPrefs.answerStyle == 'one'`; "Answer call" ›
  Swipe down to answer swaps the directions): ColorOS 17's white ball with a dark handset
  (`oneButtonWhite`), `SwipeUpButton` with `onSwipeDown`. Matched frame by frame to a ColorOS 17
  recording: the ball rests about 260 dp above the bottom edge with a green arc on the
  answering side and a red one on the declining side (short arcs as round as the ball itself, which drift away and fade once a cycle like the 2-button dashes until it is touched). It follows the finger like the 2-button
  balls, its colour blending to that side's green or red (toward Decline the handset crossfades into
  the hang-up glyph) and growing as it arms, while the arc it's pulled over fades; it arms after 80 dp.
  Released, it stays where it was let go (no further glide either way) and, once Telecom connects,
  springs from there into End over 900 ms on the glass package's bouncy spring (stretching into the pill,
  overshooting its size and place softly, then settling, turning red, its handset
  crossfading into the hang-up glyph without tipping over) while the connected controls rise in, held back until
  then. Swiping up to answer flies it down into End from where it was let go, the same way,
  over 1.1 s as it has further to come.
  Screen readers get the up
  action as the tap and the down one as a custom action. `IncomingControls` is keyed per call, as
  the cached engine keeps the screen between calls.

### Staying reachable while it rings

A banner can go before the call does, and no app is told. So `telecom/RingWatch.kt` looks again every
6 s until the call stops ringing (`ringStep` decides, `RingWatchTest` covers it):

- A vivo without its island (below Android 16, or switched off), unlocked, with the call screen not in
  front: the banner is posted again. That includes one the user swiped away, since Android doesn't say
  which it was. Only there: no other phone was reported to hide it, and each post could open ColorOS's
  capsule or HyperOS's island again. `RingingCallUnreachable` shows whether another phone needs it.
- Everywhere else, a ringing notification that's gone altogether is put back, once.
- Where no banner can show (notifications off, or their pop-up turned down): the call screen opens,
  until it has been in front once for this call.
- Ringer silenced with a key, or Do Not Disturb keeping the call quiet: only a missing notification is
  put back. While Do Not Disturb is on, the notification names its caller's number (never a hidden or
  vault one), so the banner gets through by the same rule as the ring.
- Locked, or in vivo's island: nothing, as those stay up by themselves.

Opening One Dialer goes to the ringing call (`MainActivity.onStart`), except within 2 s of leaving the
call screen, and the nav bar's green button shows for a ringing call too. Both open it as Full screen
style does, so no banner stays on top (`DialerInCallService.openRinging`). Leaving the call screen while
it rings brings the banner back. Answer keeps the call in the banner only where it has somewhere to
stay (`keepsAnswered`: vivo's island, or a Live Alert); anywhere else it opens the call screen.

## Connected and keypad

Controls crossfade between incoming, connected and ended (350 ms). The header fades in
(450 ms) when the call screen opens.
The header sits slightly above the centre of the space the controls leave.

- **Action circles** (`CallAction`):
  - The frosted `CallBody` finish (milky wash, edge glow lit from below, 3D lips along the top and bottom), shared with keypad keys. Nothing is blurred.
  - **Wallpaper colour (Full call screen effects only)**, as on ColorOS 17, where the controls take the contact photo's colour:
    - `callShade` is the wallpaper's deep colour: a photo's main colour (`photoTones`, measured once with the rest of its `PhotoMood`) or the gradient's. A photo's is only as strong as the part of it that has colour, as shown (none at a twentieth, all from a quarter on; near black doesn't count), so a face in a grey street or a Black & white photo gives plain grey glass, not brown. `CallBackdrop` darkens the lower half of its fades toward it instead of black, and hands it to the controls as `CallTone`.
    - A photo's frosted copy under the controls (`CallPhoto.frost`, `tint`) is blurred twice as softly and washed in a far wider, darker, more saturated blur of the photo, fading in from 48% to 80% of the height, so the buttons sit on the photo's own deep colour, lighter toward the top and with no edge. The frost itself fades in from 48% to 68%.
    - `CallFrost` passes the `CallTone` to `TintedCallBody.tint`: the wash is a rich shade of it (`_milk`) rather than white, and the edge glow, lips and highlights a pale one (`_pale`), on the round buttons and the in-call keys alike. Round buttons also get `shine`: a top-left highlight, a shade toward the bottom and an inner glow from the rim toward the centre in the glass's colour.
    - Reduced and Off, the main app's keypad, and the solid buttons (End, Answer, Decline, a lit control) are unchanged.
  - Turning an action on grows a white fill out from the icon on the bouncy glass spring (`GlassSpringCurve`). The icon colour animates and the icon crossfades.
  - Unavailable actions (Hold while dialing) show as an outline, not a dim fill.
  - Press feel from the package's `GlassButton.custom`: squeeze, stretch toward the finger and glow. It reads raw pointer events only, so taps, tooltips and semantics stay on the inner `IconButton`.
- **Row**: Mute, Hold, Note (or Merge), Add call.
- **Third slot**: Note on a single call. It opens a floating sheet over the call that saves as you type, so the note survives the other side hanging up. Notes are stored in `DialerPrefs` as `call_note_<number>_<millis>`, and Recents call details show each note under the logged call it was taken during. The slot becomes Merge once two calls can merge.
- **Icons** are 46% of the circle. Dial pad uses `DialPadGlyph`, ColorOS's 3×4 grid of 12 dots (Material's dialpad has 10).
- **Answer, Decline and the 1-button ball** wear the same raised finish as the End pill below (`raisedBody`, in `answerGreen`, `endRed`, or the white ball's colour as it turns), with a drop glow that brightens as the drag arms; the Answer flight starts in it. Answer's handset is drawn at the hang-up glyph's size (`CallGlyph` alone draws it 6% smaller, which read as a smaller icon beside Decline's).
- **End call**: a squircle-ended tomato-red pill (`endPillBody`, sampled off a ColorOS 17 screenshot): solid and opaque, with no glass sheen over it, and shaped by light along its edge so it reads as a raised cushion: a thick soft glow hugs the bottom edge and curves up around the ends (six stacked strokes reaching 18% of the height in, not a blur), a thin highlight runs along the top, the top half is a shade deeper, and only a faint glow falls under it. The Answer flight lands in the same finish, its glass sheen fading out with the green. As on ColorOS 17 it is a little smaller than its row: 90% of the circles' height, centred on them, and 87.5% of the space between Speaker and Dial pad. Its press comes from a `GlassButton.custom` in `GlassButtonStyle.transparent` (the package's glow and stretch, no glass body). Once tapped it draws in to a circle and dims. If Telecom hasn't ended the call within 3 s, it becomes tappable again.
- **Entrance**: when the connected or dialing controls appear, the action row and the bottom row fade and rise 16 px, staggered (520 ms total). Reduced motion skips it.
- **Header** (ColorOS 17):
  - Name 36 px semibold (28 compact), tracked tight (-0.8, -0.6 compact), then the number (17 px,
    tabular digits) and the city (15 px), all white like the name, on lines of their own: 6 px under the name, 2 px
    apart, 20 px (16 compact) above the status line.
  - Every line has a soft shadow (black 40%, blur 16, 1 px down), so it reads over a picture
    background, where the top fade is thin; on the aurora it doesn't show.
  - The status line: small glyphs (HD call, Wi-Fi calling, and on dual-SIM phones a small white outlined SIM card with its slot number) followed by the timer or status as plain text: 20 px medium, white, tracked +0.4, tabular digits. No pill or live dot, and no chip row.
  - While dialing, "Calling" fills in its dots.
- **Status chip**: "Muted" shows under the timer. An audio route change shows a 1.5 s chip ("Speaker on", "Bluetooth"). On hold the header stays bright and "On hold" blinks (20% to full, 650 ms each way).

The panel's height opens on the glass package's smooth spring (`GlassSpring.smooth`, 700 ms,
no overshoot, 1% snap tolerance) and collapses over 450 ms, ease-in-out. The keys and the action row don't ride
it: they play two scripts on their own 450 ms clock (`_keysIn`), one for opening and one for closing, both measured
per frame off a 120 fps ColorOS 17 recording (`Images/call.mp4`, local only). A toggle mid-way rewinds the script that is playing, so nothing jumps.

- **Action row**: opening, each button shrinks to half around a point just under its circle and fades out, both in a straight line over 105 ms. Closing, the row waits 200 ms for the keys to go, then each button grows back from half (170 ms) and fades in (250 ms), both decelerating.
- **Keys**: squircle-ended keys (a superellipse, `bodyPath`, rather than true semicircle ends), three across (ColorOS 17). They only slide and fade: no scaling, no sideways motion. Opening, the keypad spreads up out of the bottom row: every key starts 36% of the way down toward the bottom row's top edge (so upper rows come further), reaches its place at 133 ms, goes 3% past it by 200 ms and eases back by 390 ms (`_spread`). Rows fade in bottom-up 29 ms apart (`* 0 #` first), each slower than the one below (110, 147, 184, 221 ms, decelerating); each row up trails the spread by 11 ms, and in each row the middle key leads its neighbours by 18 ms. Closing has no cascade: every key sinks back toward the bottom row at a steady rate (a third of the way by the end) and fades out together in 160 ms. Presses get the same `GlassButton` squeeze and glow.
- **Header**: nothing slides, and every fade is fast-out slow-in. Opening, the caller (name, number,
  photo, timer) fades out in place over 180 ms; 215 ms after the tap a small centred timer fades in
  at the top over 210 ms. Closing, that timer goes at once and the caller fades back in over 380 ms. Typed digits show
  above the keys. When the call ends the caller comes back, even with the keypad still open.
- **Held call**: its card takes the top of the screen (the gap above the caller closes), 24 px (16
  compact) above the caller. It blurs what's behind it (σ 24, a light dark wash) under the call
  glass, since a caller's photo is sharp up there; with Call screen effects off it's solid instead.
  The contact's full-size photo (cached per call) keeps the small avatar sharp. Only its two round
  buttons act: a call-glass Switch and a red End (the incoming screen's Decline, small).
- **Spacing**: with the keypad open, the gap above the bottom row is a little more than the gap between key rows (10 px more; 6 compact). Labels sit in a 32 px box, enough for two lines, so the rows stay close when the keypad is closed.
- **Bottom row**: Speaker, End call and Dial pad never move. Dial pad lights white while the keypad is open, as on ColorOS. Upper
  input is blocked while the panel animates in either direction.
- **Back** closes the keypad.
- **Reduced motion** snaps every transition.

## Verification

The static control wash, glow and rim are rasterized once at device pixel ratio,
then reused while the controls move and scale. Their image is regenerated when
size, radius or pixel ratio changes and disposed with the control. Text, icons and
press feedback remain live. Nothing in the call screen blurs per frame any more:
the per-control backdrop blur was removed, and the backdrop is a painted gradient.

On the V2413, the 2026-10-18 connected-keypad profile traces showed median
`GPURasterizer::Draw` time dropping from 5.37 ms to 4.56 ms and P95 from 8.95 ms
to 8.34 ms. The user also reported smoother toggles. These are individual-device
comparisons, not a guarantee that every frame stays within the 8.33 ms budget.

Profile builds save their VM-service URI to `dialer-vm-service.txt` in the app's
temporary directory, allowing local USB attachment when log discovery fails.
Release builds omit this diagnostic path.

- `flutter analyze`
- `flutter test` (89 tests, including the call-screen and slide-handle cases)
- `cd android && ./gradlew :app:testDebugUnitTest` (includes `NumberDisplayTest`)
- Render previews with real fonts:
  `flutter test test/in_call_screen_test.dart --plain-name "render One UI call previews" --dart-define=PREVIEW_FONT=<path-to-roboto-regular.ttf>`.
  The PNGs (ringing, tinted, private, active, keypad, compact, landscape) are
  written to `build/call-previews/`.
- Judge animation smoothness on a phone with `flutter run --profile`, never in a
  debug build.

## Video calls

Carrier video (ViLTE/ViNR) is Android's IMS stack's stream and camera, shown by us. `telecom/VideoCalls.kt` keeps one session per call that has a `VideoCall` (from the start, so the other side's ask to switch to video arrives), and makes two Flutter textures of the in-call engine (`SurfaceProducer`s) only when the call screen shows video: the other side's picture (`setDisplaySurface`) and our camera's preview (`setPreviewSurface`, with `setCamera`). They're dropped when the call goes back to voice or ends. `VideoCallView` (`lib/features/in_call/video_call_view.dart`) draws them under the header and controls, in place of the aurora; More holds Camera on/off, Flip camera and Switch to voice call. A ringing video call answers with the camera on (after the camera permission; without it, as voice), and shows an Answer as voice call pill. The speaker turns on once per video stretch, only from the earpiece.

Apps' video calls (WhatsApp, Telegram, Meet...) aren't ours: `placeVideoCall` (`lib/widgets/place_video_call.dart`) opens the contact's video row in its app. Carrier video is its first option when a SIM's account has `CAPABILITY_VIDEO_CALLING` (or, in a call, when the call can switch).

Test without a second phone: the debug fake line rings a video call with a moving test pattern (`--ez video true`), and `--ez ask_video true` has the latest fake call ask to switch to video.
