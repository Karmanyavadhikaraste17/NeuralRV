# KLayout batch script: render a GDS to PNG.
#   klayout -zz -rd gds=<in.gds> -rd lyp=<layer props .lyp> -rd png=<out.png> -rd w=2400 -r render_gds.py
import pya
gds, png = gds, png  # noqa: F821  (set by -rd)
width = int(globals().get("w", "2400"))
lv = pya.LayoutView()
lv.load_layout(gds, True)
lyp_file = globals().get("lyp", "")
if lyp_file:
    lv.load_layer_props(lyp_file)
# optional: show only some GDS layers, e.g. -rd only=68/20,69/20,70/20,71/20
only = globals().get("only", "")
if only:
    keep = set(only.split(","))
    it = lv.begin_layers()
    while not it.at_end():
        lp = it.current()
        src = "%d/%d" % (lp.source_layer, lp.source_datatype)
        lp.visible = src in keep
        lv.set_layer_properties(it, lp)
        it.next()
lv.max_hier()
lv.set_config("background-color", "#ffffff")
lv.set_config("grid-visible", "false")
lv.set_config("text-visible", "false")
lv.zoom_fit()
bbox = lv.active_cellview().cell.dbbox()
height = max(200, int(width * bbox.height() / bbox.width()))
lv.save_image(png, width, height)
print("wrote", png, width, height)
