// Raster icon derivatives use fixed, bounded area sampling and preserve alpha.
package assets

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"strconv"
)

func IconVariants(name string, raw []byte) (map[string][]byte, error) {
	if err := ValidateIcon(name, raw); err != nil {
		return nil, err
	}
	if name != "icon.png" {
		return nil, nil
	}
	source, err := png.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, fmt.Errorf("invalid PNG icon: %w", err)
	}
	variants := make(map[string][]byte, 4)
	for _, size := range []int{32, 64, 128, 256} {
		output := image.NewNRGBA(image.Rect(0, 0, size, size))
		scale := source.Bounds().Dx() / size
		for y := range size {
			for x := range size {
				var red, green, blue, alpha uint64
				for sy := y * scale; sy < (y+1)*scale; sy++ {
					for sx := x * scale; sx < (x+1)*scale; sx++ {
						r, g, b, a := source.At(sx, sy).RGBA()
						red += uint64(r)
						green += uint64(g)
						blue += uint64(b)
						alpha += uint64(a)
					}
				}
				if alpha != 0 {
					output.SetNRGBA(x, y, color.NRGBA{R: uint8((red*255 + alpha/2) / alpha), G: uint8((green*255 + alpha/2) / alpha), B: uint8((blue*255 + alpha/2) / alpha), A: uint8((alpha + uint64(scale*scale*257)/2) / uint64(scale*scale*257))})
				}
			}
		}
		var encoded bytes.Buffer
		if err := png.Encode(&encoded, output); err != nil {
			return nil, err
		}
		variants["icon-"+strconv.Itoa(size)+".png"] = encoded.Bytes()
	}
	return variants, nil
}
