# Design

- `logo-source.jpg`: the Moor Cat logo as supplied (Jason, 2026-12-02), 1408×768.
- The app icon has two images in `MoorCat/Assets.xcassets/AppIcon.appiconset` (Jason,
  2026-12-06). Both show the full round badge, 940 px wide, centred on a 1024×1024 canvas.
  - `AppIcon-1024.png` (light): the badge on black, with no alpha.
  - `AppIcon-dark-1024.png` (dark): the badge on a transparent background. iOS draws its own
    dark background behind it, as Apple's asset-catalog guide says to.
- To make both images again from `logo-source.jpg` (ImageMagick 7; the badge centre is
  (703,384), radius 293):
  ```sh
  magick design/logo-source.jpg -crop 600x600+403+84 +repage badge.png
  magick -size 600x600 xc:black -fill white -draw "circle 300,300 300,7" -alpha off -type Grayscale mask.png
  magick badge.png mask.png -compose Multiply -composite badge-black.png
  magick badge-black.png -filter Lanczos -resize 940x940 -background black -gravity center \
    -extent 1024x1024 -type TrueColor AppIcon-1024.png
  magick badge-black.png mask.png -compose CopyAlpha -composite -filter Lanczos -resize 940x940 \
    -background none -gravity center -extent 1024x1024 AppIcon-dark-1024.png
  ```
- Earlier icon (2026-12-02 to 2026-12-06): a 380 px square from inside the badge, so the jungle
  filled the whole tile.
