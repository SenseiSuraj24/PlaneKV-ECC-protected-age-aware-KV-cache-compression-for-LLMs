"""Render a routed GDS to PNG with KLayout (pip klayout). usage: gds lyp out px mode"""
import sys, klayout.lay as lay
gds, lyp, out = sys.argv[1], sys.argv[2], sys.argv[3]
px = int(sys.argv[4]); mode = sys.argv[5] if len(sys.argv) > 5 else "full"
show = {"full": ("nwell","diff","tap","poly","li1","met1","met2","met3","met4","met5"),
        "cells": ("nwell","diff","poly","li1","met1")}[mode]
lv = lay.LayoutView(); lv.load_layout(gds, True); lv.load_layer_props(lyp); lv.max_hier()
it = lv.begin_layers()
while not it.at_end():
    p = it.current(); n = (p.name or "").split(".")[0].split(" ")[0].lower()
    p.visible = (n in show) and ("label" not in (p.name or "").lower()) and ("pin" not in (p.name or "").lower())
    it.next()
lv.set_config("text-visible", "false"); lv.set_config("background-color", "#101418")
lv.set_config("grid-visible", "false"); lv.zoom_fit(); lv.save_image(out, px, px)
