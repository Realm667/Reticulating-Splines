# Third-party notices

OpenSC2K is MIT licensed (see `LICENSE`). The OpenSC2K source code, including
the Rust code in `native/audio` that loads FluidSynth, is MIT licensed.

OpenSC2K packages also contain the separate works below. Each keeps its own
license. The license texts are in `game/assets/licenses` (in packages:
`licenses`, and in the game under **About > Licenses**). Developer details are in `docs/fluidsynth.md`.

## Supermall and landmarks

Wren M. Weburg created the six Mall of America tiles used for the Supermall
and the 14 architectural landmarks in Reticulating Splines. The landmark source IDs
and hashes are listed in `game/assets/expanded/landmarks.json`. He granted permission on 14 December 2026 to use
his own work in this project with credit. The artwork is separate from the
MIT source license. See `game/assets/expanded/provenance.json` for the
Supermall source and the changes made for the game.

## Weather recordings

- Files: `game/assets/audio/weather/*.ogg`.
- License: CC0 1.0 Universal, separate from the project's MIT source license.
- Rain (loopable), recordings 1 and 2, by Ylmir:
  <https://opengameart.org/content/rain-loopable>.
- Thunder 5, 6, 7 and 9, by LukaCafuka:
  <https://freesound.org/people/LukaCafuka/packs/41572/>.
- STE-050-quiet rumble thunder.wav, by tams_kp:
  <https://freesound.org/people/tams_kp/sounds/653664/>.
- Rain keeps the original loop audio. The public high-quality thunder previews
  were filtered to reduce background rain, faded and encoded as Ogg Vorbis.
  Individual links, hashes and processing are in the adjacent `sources.json`.
- Full dedication and credits: `game/assets/licenses/Weather-Audio-CC0.txt`,
  also available in the game under **About > Licenses > Weather recordings**.

## FluidSynth 2.6.1 shared library

- File: `libfluidsynth-3.dll` (Windows), `libfluidsynth.3.dylib` (macOS,
  `OpenSC2K.app/Contents/Frameworks`), `libfluidsynth.so.3` (Linux).
- License: GNU Lesser General Public License, version 2.1 or later
  (`LGPL-2.1.txt`).
- Copyright (C) 2003 Peter Hanappe and others. See `fluidsynth-AUTHORS.txt`.
- Source: <https://github.com/FluidSynth/fluidsynth>, tag `v2.6.1`, unchanged.
- OpenSC2K does not link FluidSynth. It opens the shared library at run time
  and calls only its public C API. You can replace the library with your own
  build of a compatible FluidSynth 2.x library with the same file name.
- The library is built by `tools/build_fluidsynth.py` with these unchanged
  libraries inside it. Their complete corresponding source is published with
  each release as `OpenSC2K-<version>-fluidsynth-source.zip`, and the build
  script names each upstream archive and its SHA-256 hash.

| Library | Version | License | Notice file |
| --- | --- | --- | --- |
| libsndfile | 1.2.2 | LGPL-2.1-or-later | `libsndfile-COPYING.txt`, `libsndfile-AUTHORS.txt` |
| libsndfile GSM 6.10 codec | 1.2.2 | Permissive (Degener and Bormann) | `libsndfile-GSM610-COPYRIGHT.txt` |
| libsndfile ALAC codec | 1.2.2 | Apache-2.0, Copyright (c) 2011 Apple Inc. | `Apache-2.0.txt` |
| libogg | 1.3.6 | BSD-3-Clause | `libogg-COPYING.txt` |
| libvorbis | 1.3.7 | BSD-3-Clause | `libvorbis-COPYING.txt` |
| libFLAC | 1.5.0 | BSD-3-Clause | `flac-COPYING.Xiph.txt` |
| Opus | 1.5.2 | BSD-3-Clause | `opus-COPYING.txt` |
| GCE-Math (build-time headers) | commit 012ae73c | Apache-2.0 | `Apache-2.0.txt`, `gcem-NOTICE.txt` |
| Signalsmith Audio basics | commit 012d2be1 | MIT | `signalsmith-basics-LICENSE.txt` |
| Signalsmith Audio linear | 0.3.1 | MIT | `signalsmith-linear-LICENSE.txt` |
| Signalsmith Audio DSP | 1.7.1 | MIT | `signalsmith-dsp-LICENSE.txt` |
| Signalsmith Audio Hilbert IIR | 1.0.0 | 0BSD | `signalsmith-hilbert-iir-LICENSE.txt` |

## QuickJS-ng 0.17.0

- File: inside the scripting library, `opensc2k_scripting.dll` (Windows),
  `libopensc2k_scripting.dylib` (macOS) and `libopensc2k_scripting.so` (Linux).
- License: MIT. Copyright (c) 2017-2026 Fabrice Bellard, Copyright (c)
  2017-2024 Charlie Gordon, Copyright (c) 2023-2026 Ben Noordhuis, Copyright (c)
  2023-2026 Saúl Ibarra Corretgé.
- License text: `game/assets/licenses/quickjs/QuickJS-ng-LICENSE.txt` (in
  packages: `licenses/quickjs`, and in the game under **About > Licenses**).
- Source: <https://github.com/quickjs-ng/quickjs>, tag `v0.17.0`, unchanged.
  The used files are in `native/core/scripting/quickjs`. See `docs/native-scripting.md`.

## Rust crates and ported code in the native libraries

| Work | Used in | License | License text |
| --- | --- | --- | --- |
| [miniz_oxide](https://github.com/Frommi/miniz_oxide) 0.9 | ZIP members (`opensc2k_formats`, `opensc2k_simulation`) | MIT, Zlib or Apache-2.0 (MIT chosen) | `game/assets/licenses/rust/miniz_oxide-LICENSE-MIT.txt` |
| [adler2](https://github.com/oyvindln/adler2) 2.0 | Adler-32 for miniz_oxide | 0BSD, MIT or Apache-2.0 (0BSD chosen) | `game/assets/licenses/rust/adler2-LICENSE-0BSD.txt` |
| [FastNoiseLite](https://github.com/Auburn/FastNoiseLite) | The 2D OpenSimplex2S noise of New City terrain, ported to `native/core/sim/src/sim/new_city/noise.rs` | MIT. Copyright (c) 2023 Jordan Peck and contributors | `game/assets/licenses/rust/FastNoiseLite-LICENSE.txt` |

In packages, the license texts are in `licenses/rust`.

## Legacy FluidR3Mono GM sidecar (Linux packages)

- Legacy Linux sidecar: `FluidR3Mono_GM.sf3`, beside the executable. The same bank is also bundled inside the resource pack on every platform. System banks remain selectable in place.
- Version 2.312, as MuseScore 2.3.2 includes it (`share/sound`), unchanged.
- License: MIT. Copyright (c) 2000-2002, 2008 Frank Wen; mono version
  Copyright (c) 2014-16 Michael Cowgill; Temple Blocks by Ethan Winer;
  Drumline Percussion by Michael Schorsch.
- License text: `game/assets/licenses/fluidr3mono/FluidR3Mono-License.txt`
  (public desktop packages: `licenses/fluidr3mono`; also included in the resource pack).

## Classic interface fonts

Pixelated MS Sans Serif and MS Sans Serif Bold by lou (2017), created with
FontStruct, use CC BY-SA 3.0. The files from 98.css 0.1.21 were converted
losslessly from WOFF2 to TTF; glyphs and embedded metadata are unchanged.
These fonts retain their own CC license, independently of the MIT-licensed
98.css stylesheet. Attribution, source URLs and the full license are in
`game/assets/licenses/classic-font/` (in downloads: `licenses/classic-font/`;
in game: **About > Licenses**).

## Reticulating Splines replacement packs

Daniel Gimmer's replacement artwork, music and sound contributions use CC BY 4.0.
See `game/assets/licenses/Reticulating-Splines-assets.txt` and `CC-BY-4.0.txt`
(in downloads: `licenses/`; in game: **About > Licenses**).
Existing CC0/public-domain audio source entries keep their documented terms;
see `packs/standalone-audio/provenance.json` (in downloads:
`licenses/reticulating-splines/audio-provenance.json`).

## Rust credential and platform dependencies

The locked dependency inventory, upstream license and attribution texts are in `licenses/rust/dependencies` (source: `game/assets/licenses/rust/dependencies`). This is a workspace superset; each platform uses a subset. It includes keyring and the Secret Service/DBus backend. Vendored DBus keeps its upstream license notices.

Unmodified godot-rust bindings use MPL-2.0. Their exact source archives, and all other locked Rust dependency sources, are provided in `ReticulatingSplines-0.3.0-rs.8-rust-sources.zip` alongside this release. Each crate retains its own license and copyright notices; the game license does not replace them.


## Bundled MIDI sound sets (all platforms)
FluidR3Mono GM 2.312 and MuseScore General 0.2 are MIT licensed. GeneralUser GS
2.0.3 uses GeneralUser GS License 2.0, which permits use in software; its author
notes uncertainty about the origin of some samples. The original unmodified
licenses, author notices and MuseScore sample-source list are in
`game/assets/licenses/{fluidr3mono,musescore-general,generaluser-gs}` and About.
Exact upstream URLs and SHA-256 hashes: `game/assets/soundfonts/manifest.json`.
The banks are shipped in the game resource pack and extracted to a versioned
local cache for FluidSynth. No Windows/macOS system sound banks are copied.
