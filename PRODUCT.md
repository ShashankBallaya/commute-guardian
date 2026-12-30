# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users
Suburban rail commuters who sleep, read or scroll on the train, launching with the Mumbai local network. They ride daily, often standing in a packed coach, one hand free, on a budget Android phone (Android is 90 to 95 percent of the market). Many are half asleep when the product matters most.

## Product Purpose
Wake the rider before their stop and name each station on the way, so they can stop watching for it. Success is a rider who trusts it enough to sleep.

## Positioning
The alarm follows the train's real position along the line, on the phone alone: no timetable, no railway API, no account, no signal needed after install. It announces every station, then escalates until the rider answers.

## Operating Context
- Primary channel is audio in the earphones, plus vibration. The screen is a glance, not a companion: the phone is in a pocket with the screen locked for most of a ride.
- Three moments carry the product equally (confirmed by the owner, 29 Dec 2026): starting a ride, the one-second glance during it, and answering the alarm half asleep.
- Night trains, sunlit platforms, moving coaches.

## Capabilities and Constraints
- Screens: Home, destination picker, route choice, preparing, Travel Mode, wake alert, arrival, history, speed, settings, battery guidance, onboarding.
- Origin is always detected from GPS and never picked. A saved or recent ride starts in one tap plus a 3 second cancel window.
- Ending a ride is a hold. Answering the alarm is one tap, or play/pause on the earphones.
- 127 stations, 11 lines. Names up to "Seawoods Darave" and in English, Hindi and Marathi data.
- Flutter, one codebase for Android and iOS. Must stay smooth on a OnePlus 3T class phone.
- Vocabulary: Journey (the plan), Ride (one execution), Travel Mode (the rider-facing name for a live ride), Announcement.
- No timetable, train numbers, crowding, delays or platform predictions. Never draw them.

## Brand Commitments
- Name: Commute Guardian.
- A dark and a light version of the whole app (binding, 29 Dec 2026, replaces "dark screens everywhere" from earlier the same day). Light exists so the app can be read in sunlight.
- Crimson means end a ride and nothing else (binding, 29 Dec 2026).
- The current on-screen wording stays (binding, 29 Dec 2026).
- No em dashes in any copy.

## Evidence on Hand
Real rides logged since July 2026. No testimonials, press, ratings or user counts. Do not invent any.

## Product Principles
1. Never more taps than today.
2. The half-asleep rider is the design case, not the exception.
3. Show only what the phone knows. Say plainly when it does not know.
4. Character of its own: clean but generic is a failure.
5. A cheap phone is the reference phone.

## Accessibility & Inclusion
48 dp touch floor, body contrast at 4.5:1 or better, no meaning carried by colour alone, system font scaling respected without overflow, reduced motion respected, screen reader labels on every control.
