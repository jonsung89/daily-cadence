# The sign-in video

`welcome-light.mp4` and `welcome-dark.mp4` in the app's `Resources` folder are made here from "A year in fast forward" on the page one folder up. The light one ends in the afternoon and the dark one at dusk.

1. **Film the island.** `film.swift` is a small app around the app's own `Features/Island` code. Build it for a simulator with a 1206 × 2622 screen (iPhone 17 Pro), run it with `-year 1`, and add `-dusk 1` for the dark one. Record the simulator from before the light turns to daylight until it prints `MARK end`. It needs one change to a copy of `IslandWorld`: a `handSet` flag that stops `applySky` from setting `palette.leaves` and `palette.snow`.
2. **Cut it up.** `./prepare.sh light film.mov 10.06 out`, where the number is when it printed `MARK start`, in seconds into the recording.
3. **Draw it.** `python3 serve.py out 54992`, open `http://localhost:54992/export.html` and run `run()` in the console. `at` says how far it is.
4. **Join it.** `./encode.sh out/frame welcome-light.mp4`. The last frame also goes in `WelcomeFilmEnd` in the asset catalog, for Reduce Motion.
