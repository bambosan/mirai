<img src="screenshot.png" alt="Mirai" width="100%">

# Mirai

Mirai is a realism-focused reboot of the original [Mirai Shader](https://github.com/bambosan/Mirai-Shader) for Minecraft: Bedrock Edition. By heavily modifying the Vibrant Visuals pipeline and rebuilding nearly all RenderDragon materials.

More details are on the [project page](https://bambosan.github.io/mirai/).

## Build

You need Python 3.10 or later. The build script installs Lazurite and downloads the Albite compiler if they are missing. The compiler supports Linux and Windows on x86-64.

```bash
python build.py android    # or windows, ios
python build.py all        # every target
```

Compiled `.material.bin` files are written to `output-<platform>/`. The script does not create a `.mcpack`. To make one, copy the files into a `materials/` folder inside a copy of `pack/` and zip it.

Run `python build.py -h` for options such as `-m` (build specific materials) and `-f` (full rebuild).

## License

MIT. See [LICENSE](LICENSE).
