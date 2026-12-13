package assets

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"strconv"
	"testing"
)

func TestIconVariantsPreserveColorAlphaAndDimensions(t *testing.T) {
	source := image.NewNRGBA(image.Rect(0, 0, 1024, 1024))
	for y := range 1024 {
		for x := range 1024 {
			if x%2 == 0 {
				source.SetNRGBA(x, y, color.NRGBA{R: 255, A: 255})
			} else {
				source.SetNRGBA(x, y, color.NRGBA{B: 255})
			}
		}
	}
	var original bytes.Buffer
	if err := png.Encode(&original, source); err != nil {
		t.Fatal(err)
	}
	variants, err := IconVariants("icon.png", original.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	again, err := IconVariants("icon.png", original.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	for _, size := range []int{32, 64, 128, 256} {
		name := "icon-" + strconv.Itoa(size) + ".png"
		raw := variants[name]
		decoded, err := png.Decode(bytes.NewReader(raw))
		if err != nil {
			t.Fatal(err)
		}
		if decoded.Bounds() != image.Rect(0, 0, size, size) || !bytes.Equal(raw, again[name]) {
			t.Fatalf("invalid or nondeterministic %s", name)
		}
		for y := range size {
			for x := range size {
				pixel := color.NRGBAModel.Convert(decoded.At(x, y)).(color.NRGBA)
				if pixel != (color.NRGBA{R: 255, A: 128}) {
					t.Fatalf("transparent blue contaminated red edge: %s (%d,%d)=%v", name, x, y, pixel)
				}
			}
		}
		if len(raw) >= len(original.Bytes()) {
			t.Fatalf("%s not smaller than source: %d >= %d", name, len(raw), original.Len())
		}
	}
}

func TestIconVariantsRejectUnsafePNGAndPreserveSVG(t *testing.T) {
	var valid bytes.Buffer
	if err := png.Encode(&valid, image.NewNRGBA(image.Rect(0, 0, 1024, 1024))); err != nil {
		t.Fatal(err)
	}
	var wrongSize bytes.Buffer
	if err := png.Encode(&wrongSize, image.NewNRGBA(image.Rect(0, 0, 32, 32))); err != nil {
		t.Fatal(err)
	}
	for name, raw := range map[string][]byte{"oversized": bytes.Repeat([]byte{0}, (4<<20)+1), "wrong-dimensions": wrongSize.Bytes(), "truncated": valid.Bytes()[:40]} {
		t.Run(name, func(t *testing.T) {
			if _, err := IconVariants("icon.png", raw); err == nil {
				t.Fatal("invalid PNG accepted")
			}
		})
	}
	svg := []byte(`<svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0h10v10z"/></svg>`)
	variants, err := IconVariants("icon.svg", svg)
	if err != nil || len(variants) != 0 {
		t.Fatalf("vector icon rasterized: %v, %v", variants, err)
	}
}
