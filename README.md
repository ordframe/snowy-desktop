# Snowy Desktop

Light snowfall over your Windows desktop. The snow drifts on top of your windows on every monitor, and clicks go straight through it.

The whole program is one file, `Snow Overlay.cmd`. There is nothing to install.

## Getting started

1. Download `Snow Overlay.cmd`.
2. Double-click it. The first start takes a moment because it builds the program from the source code in the file.
3. Right-click the snowflake icon in the system tray to change the settings.

To stop the snow, choose **Quit** in the tray menu or run `Snow Overlay.cmd` again.

You need Windows 10 or 11. The build uses the C# compiler from .NET Framework 4, which comes with Windows.

## Settings

| Setting | Options | Default |
| --- | --- | --- |
| Pause | On, off | Off |
| Pause on fullscreen | On, off | On |
| Shape | Round, Square | Round |
| Amount | Light, Normal, Heavy | Normal |
| Visibility | Subtle, Medium, Strong | Subtle |
| Start with Windows | On, off | Off |

**Pause on fullscreen** hides the snow while a game, video or other window is fullscreen or borderless fullscreen. It works per monitor, so a game on one screen doesn't stop the snow on the other. Normal maximized windows don't count as fullscreen.

Your settings are saved, except **Pause**, which is always off after a restart.

## Uninstall

Turn off **Start with Windows**, quit the program, then delete `Snow Overlay.cmd` and the folder `%LOCALAPPDATA%\SnowOverlay`.

## Changing the code

The C# source is in `Snow Overlay.cmd`, below the batch part at the top. The built program is reused on later starts, so raise the number in `SnowOverlay-3.exe` near the top of the file whenever you change the code. Otherwise the old version keeps running.

## License

[MIT](LICENSE)
