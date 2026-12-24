# Image assets

Images used by the repository README and the GitHub social preview. None of them contains game graphics, ROM data or any third-party asset: they show only the Tetherwalk logo and the portal's own interface.

| File | Size | What it is | Source |
| --- | --- | --- | --- |
| `logo-dark.svg`, `logo-light.svg` | 640x192 | The Tetherwalk mark and wordmark, for dark and light backgrounds. | The project's pixel mark, recoloured for each background. |
| `banner.png` | 1280x320 | Wide banner. | Rendered headless from the mark and the site font (Atkinson Hyperlegible Next, SIL OFL). |
| `social-preview.png` | 1280x640 | GitHub social preview, content inside the safe area. | Same as the banner. |
| `screen-lobby.png` | 940x740 | Portal home: my games and ROM library (sample names). | Portal screenshot tool, 1366x768, English, dark theme. |
| `screen-host.png` | 860x420 | Hosting a game: QR code and room code. | Same. |
| `screen-join.png` | 620x340 | Joining with a code. | Same. |
| `screen-settings.png` | 920x768 | Settings: rules profiles. | Same. |
| `demo-pairing.gif` | 800x450 | Pairing flow: new game, host, join. | Slideshow of the portal screenshots above. |
| `demo-story.gif` | 800x450 | Continuing a shared game and waiting for the partner. | Same. |
| `demo-battle.gif` | 800x450 | Settings pages: partner indicator, overlays, general. | Same. |

The screenshots come from `node portal/shots.mjs pc-1366x768 --lang=en --theme=dark`; screens that show the game picture are never used. The GIFs are built with ffmpeg (palettegen, 10 fps, 2.2 s per frame).

On 2026-12-24 the title-bar emblem in `screen-lobby.png`, `demo-pairing.gif` and `demo-story.gif` was painted over with the 16 grid mark; the next screenshot run draws it anew.
