# Third-party notices

The [MIT license](LICENSE) covers the code of Alerts Map. The map files are made from open data and have their own licenses. The app contains no third-party code.

| File | License |
|---|---|
| `AlertsMap/Resources/map.bin`, in git | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `AlertsMap/Resources/detail.bin`, in the releases named `map-…` | [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) for the database as a whole, parts of it under CC BY 4.0 |
| Pictures of the map in `docs/images` | Made from both files, with the notices below |

If you share the built app or one of these files, keep these notices with it. If you share a changed `detail.bin`, the ODbL asks you to share it under the same license.

## map.bin

The borders of the oblasts, raions and hromadas.

- Source: [ukrainian_geodata](https://github.com/slawomirmatuszak/ukrainian_geodata), commit `811239e43aaefa07e3e23b28770731087d75456c`, by its authors, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Changes: the lines are simplified and projected, regions that were renamed after 2020 have their new names, mistakes in two records are corrected, English names are added. `scripts/map/build-map.mjs` makes all of these changes.

## detail.bin

The large map. `scripts/map/build-detail.py` makes the file and names the exact versions of the sources.

- **Roads, railways, water and settlements:** © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, [Overture Maps Foundation](https://overturemaps.org/), release 2026-12-16.0, under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Changes: selected, simplified and projected, some names of settlements are corrected.
- **Forests and built-up areas:** © ESA WorldCover project / Contains modified Copernicus Sentinel data processed by the ESA WorldCover consortium, through Overture Maps, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Changes: selected, simplified and projected.
- **Borders of the regions:** ukrainian_geodata, as above. They are stored as separate items.
- **The sea and the borders of other countries:** made with [Natural Earth](https://www.naturalearthdata.com/), public domain.

The database itself and the way to build it again are open: the file is in the releases of this repository, the scripts are in `scripts/map`.

## Data of the running app

It is not part of this repository and belongs to its services.

- Alerts: [alerts.in.ua](https://alerts.in.ua/), with the token of the user.
- Approximate targets: [NEPTUN](https://neptun.in.ua/).

## Made for this project

The icons are drawn for this project, the app icon by `scripts/make-icon.swift` from `map.bin`. The sounds are made by the code. The alerts and targets in the tests and in the pictures are invented.

## Tools

`scripts/map` uses [topojson](https://github.com/topojson/topojson) (ISC) from npm, and pyarrow (Apache 2.0), shapely (BSD) and numpy (BSD) from PyPI. They build the map files and are neither in this repository nor in the app.
