# endurance

A deterministic, seeded, streaming starfield. Native macOS on Apple
silicon, Swift and Metal, nothing outside Apple's frameworks. No star
is ever stored: every one is recomputed from `(seed, address)` on
demand, so a seed is a complete save file and a coordinate is a
shareable location. It is the background that gargantua's escaped rays
shade; the same seed produces the same sky in both programs.

![A flight along the spawn filament](docs/media/flight.gif)

Forty eight offline stills along the spawn filament, played back at
twelve frames a second.

## Requirements

Apple silicon (M1 or newer, 8 GB or more), macOS 14 or later, Swift
6.0. The Command Line Tools are enough; the shaders ship as source and
compile at launch.

## Build and run

```bash
swift build -c release
```

```bash
.build/release/endurance
```

`make app` wraps the binary in a minimal `Endurance.app` for the Dock.

```
endurance                            interactive window, default preset
endurance --seed S --mode web|spiral|uniform
endurance --preset small|default|max
endurance --camera flight|map
endurance --fps-cap 30|60|120
endurance --still out.png --width 3840 --height 2160
endurance --still out.png --at x,y,z --look yaw,pitch --scale S
endurance --cubemap out/ --face 1024 --at 0,0,0
endurance bench                      time the passes, write bench/results/<date>.json
endurance validate                   run the goldens on this machine's GPU
endurance --soak 600 --quit esc      fly at full speed and judge the soak golden
endurance --zoom-soak                three zoom round trips, judged the same way
```

When something goes wrong you get one line on stderr and a nonzero
exit: 2 operational, 64 usage, 1 for a failed golden. Screenshots land
in `~/Pictures/endurance/`; nothing else is written unasked. It runs
as an ordinary user process: no network, no admin rights, no
background agents.

| Input        | Action                                              |
| ------------ | --------------------------------------------------- |
| scroll       | zoom, exponential, toward the cursor                |
| drag         | flight: look. map: orbit the pivot                  |
| W A S D      | fly or pan; speed scales with the zoom              |
| Q / E        | descend, climb                                      |
| shift        | boost, 6x                                           |
| M            | toggle map and flight camera                        |
| F            | focus the star or cell under the cursor             |
| space        | pause and resume motion                             |
| R            | roll a new random seed                              |
| S            | screenshot (a quick tap; holding S flies backward)  |
| H            | toggle hud                                          |
| D            | debug view: sector bounds shaded by lambda (a tap; holding D flies right) |
| Esc or Cmd-Q | quit                                                |

S and D each have two jobs, so a hold flies and a tap under a quarter
second fires the action.

## Validation

`swift test` holds the CPU oracle to the goldens in `goldens/`, and
`endurance validate` holds the GPU to the oracle on your machine. Each
golden is a JSON file stating its claim, its method and its bar, so
the whole contract is reviewable as data. One golden is honest about
being red: `--zoom-soak` currently fails its luminance step bar during
the fastest dolly; the causes are understood and tracked. `make check`
runs the tests and the commit lint.

## More

How the universe function, the streamer and the far cascade work, the
two deliberate exposure choices, and everything the sky fakes:
[docs/design.md](docs/design.md). The measurements behind the tuning:
[docs/lab/](docs/lab/). Every number and its citation:
[Sources/Oracle/StarConstants.swift](Sources/Oracle/StarConstants.swift).
