import os
from pptx import Presentation
from pptx.util import Inches, Pt
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN, MSO_ANCHOR
from pptx.enum.shapes import MSO_SHAPE

def create_presentation():
    prs = Presentation()
    prs.slide_width = Inches(13.333)
    prs.slide_height = Inches(7.5)
    blank_layout = prs.slide_layouts[6]

    # Theme Colors (Dark Modern Technical / Academic Theme)
    BG_COLOR = RGBColor(15, 23, 42)       # Slate 900
    CARD_BG = RGBColor(30, 41, 59)        # Slate 800
    CARD_BORDER = RGBColor(51, 65, 85)    # Slate 700
    ACCENT_CYAN = RGBColor(6, 182, 212)   # Cyan 500
    ACCENT_BLUE = RGBColor(59, 130, 246)  # Blue 500
    ACCENT_EMERALD = RGBColor(16, 185, 129) # Emerald 500
    ACCENT_AMBER = RGBColor(245, 158, 11) # Amber 500
    ACCENT_RED = RGBColor(239, 68, 68)    # Red 500
    
    TEXT_LIGHT = RGBColor(248, 250, 252)  # Slate 50
    TEXT_MUTED = RGBColor(148, 163, 184)  # Slate 400
    TEXT_DIM = RGBColor(100, 116, 139)    # Slate 500

    def set_slide_background(slide):
        bg = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, Inches(13.333), Inches(7.5))
        bg.fill.solid()
        bg.fill.fore_color.rgb = BG_COLOR
        bg.line.fill.background()
        return bg

    def add_header(slide, category, title, subtitle):
        # Category Badge
        cat_box = slide.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.8), Inches(0.45), Inches(3.6), Inches(0.36))
        cat_box.fill.solid()
        cat_box.fill.fore_color.rgb = RGBColor(21, 94, 117) # Deep Cyan
        cat_box.line.color.rgb = ACCENT_CYAN
        cat_box.line.width = Pt(1)
        tf_cat = cat_box.text_frame
        tf_cat.word_wrap = True
        tf_cat.vertical_anchor = MSO_ANCHOR.MIDDLE
        p_cat = tf_cat.paragraphs[0]
        p_cat.text = category
        p_cat.font.name = "Segoe UI"
        p_cat.font.size = Pt(10)
        p_cat.font.bold = True
        p_cat.font.color.rgb = RGBColor(207, 250, 254)
        p_cat.alignment = PP_ALIGN.CENTER

        # Title
        t_box = slide.shapes.add_textbox(Inches(0.75), Inches(0.85), Inches(11.8), Inches(0.7))
        tf_t = t_box.text_frame
        tf_t.word_wrap = True
        tf_t.margin_left = tf_t.margin_right = tf_t.margin_top = tf_t.margin_bottom = 0
        p_t = tf_t.paragraphs[0]
        p_t.text = title
        p_t.font.name = "Segoe UI"
        p_t.font.size = Pt(26)
        p_t.font.bold = True
        p_t.font.color.rgb = TEXT_LIGHT

        # Subtitle
        s_box = slide.shapes.add_textbox(Inches(0.75), Inches(1.52), Inches(11.8), Inches(0.45))
        tf_s = s_box.text_frame
        tf_s.word_wrap = True
        tf_s.margin_left = tf_s.margin_right = tf_s.margin_top = tf_s.margin_bottom = 0
        p_s = tf_s.paragraphs[0]
        p_s.text = subtitle
        p_s.font.name = "Segoe UI"
        p_s.font.size = Pt(13)
        p_s.font.color.rgb = TEXT_MUTED

    # =========================================================================
    # SLIDE 1: Title Slide
    # =========================================================================
    slide1 = prs.slides.add_slide(blank_layout)
    set_slide_background(slide1)

    # Top Category Pill
    top_pill = slide1.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.8), Inches(0.8), Inches(4.2), Inches(0.4))
    top_pill.fill.solid()
    top_pill.fill.fore_color.rgb = RGBColor(14, 116, 144)
    top_pill.line.color.rgb = ACCENT_CYAN
    top_pill.line.width = Pt(1)
    tf_pill = top_pill.text_frame
    tf_pill.vertical_anchor = MSO_ANCHOR.MIDDLE
    p_pill = tf_pill.paragraphs[0]
    p_pill.text = "CASE STUDY • COMPUTER ARCHITECTURE"
    p_pill.font.name = "Segoe UI"
    p_pill.font.size = Pt(11)
    p_pill.font.bold = True
    p_pill.font.color.rgb = RGBColor(236, 254, 255)
    p_pill.alignment = PP_ALIGN.CENTER

    # Hero Title
    hero_box = slide1.shapes.add_textbox(Inches(0.75), Inches(1.4), Inches(11.8), Inches(1.5))
    tf_hero = hero_box.text_frame
    tf_hero.word_wrap = True
    p_h1 = tf_hero.paragraphs[0]
    p_h1.text = "Overcoming the Edge AI\nMemory Wall"
    p_h1.font.name = "Segoe UI"
    p_h1.font.size = Pt(40)
    p_h1.font.bold = True
    p_h1.font.color.rgb = TEXT_LIGHT

    # Hero Subtitle
    sub_box = slide1.shapes.add_textbox(Inches(0.8), Inches(3.1), Inches(11.5), Inches(0.8))
    tf_sub = sub_box.text_frame
    tf_sub.word_wrap = True
    p_sub = tf_sub.paragraphs[0]
    p_sub.text = "An Empirical Investigation of Tightly-Coupled Systolic Accelerators in RISC-V SoCs"
    p_sub.font.name = "Segoe UI"
    p_sub.font.size = Pt(18)
    p_sub.font.color.rgb = ACCENT_CYAN

    # 3 Summary Cards across bottom
    card_w = Inches(3.68)
    card_h = Inches(2.4)
    card_y = Inches(4.2)

    cards_meta = [
        ("RESEARCH HYPOTHESIS", ACCENT_BLUE, 
         "Can domain-specific 2D spatial architectures eliminate von Neumann memory stalls within the strict power and area constraints of an edge FPGA?"),
        ("EMPIRICAL TESTBED", ACCENT_CYAN, 
         "NeuralRV: 5-Stage RV32IM Pipelined Core + 16×16 Systolic Array NPU + Dual Ping-Pong SRAMs + Multi-Channel AXI4 Crossbar."),
        ("DEPLOYMENT & SCOPE", ACCENT_EMERALD, 
         "Targeted to Altera Cyclone IV FPGA (DE2-115). Full-stack evaluation spanning RTL Verilog design to bare-metal GCC 15 C firmware.")
    ]

    for i, (title, accent, desc) in enumerate(cards_meta):
        cx = Inches(0.8 + i * 4.0)
        c_shape = slide1.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, cx, card_y, card_w, card_h)
        c_shape.fill.solid()
        c_shape.fill.fore_color.rgb = CARD_BG
        c_shape.line.color.rgb = CARD_BORDER
        c_shape.line.width = Pt(1.2)

        # Inner text
        tb = slide1.shapes.add_textbox(cx + Inches(0.25), card_y + Inches(0.2), card_w - Inches(0.5), card_h - Inches(0.4))
        tf = tb.text_frame
        tf.word_wrap = True
        
        pt = tf.paragraphs[0]
        pt.text = title
        pt.font.name = "Segoe UI"
        pt.font.size = Pt(11)
        pt.font.bold = True
        pt.font.color.rgb = accent

        pd = tf.add_paragraph()
        pd.text = desc
        pd.font.name = "Segoe UI"
        pd.font.size = Pt(12)
        pd.font.color.rgb = TEXT_MUTED
        pd.space_before = Pt(10)

    # Footer
    fb = slide1.shapes.add_textbox(Inches(0.8), Inches(6.85), Inches(11.7), Inches(0.35))
    tf_f = fb.text_frame
    p_f = tf_f.paragraphs[0]
    p_f.text = "5-Minute Case Study Presentation • Department of Computer Science & Engineering"
    p_f.font.name = "Segoe UI"
    p_f.font.size = Pt(10)
    p_f.font.color.rgb = TEXT_DIM

    # =========================================================================
    # SLIDE 2: The Research Problem (The Memory Wall)
    # =========================================================================
    slide2 = prs.slides.add_slide(blank_layout)
    set_slide_background(slide2)
    add_header(slide2, "01 • RESEARCH MOTIVATION & PROBLEM",
               "The Memory Wall at the Edge",
               "Why general-purpose microcontrollers starve when executing deep neural workloads")

    # Banner
    banner = slide2.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.8), Inches(2.1), Inches(11.733), Inches(0.8))
    banner.fill.solid()
    banner.fill.fore_color.rgb = RGBColor(24, 34, 53)
    banner.line.color.rgb = ACCENT_BLUE
    banner.line.width = Pt(1.5)
    tf_b = banner.text_frame
    tf_b.vertical_anchor = MSO_ANCHOR.MIDDLE
    p_b = tf_b.paragraphs[0]
    p_b.text = "Core Thesis: For matrix-heavy edge AI, raw compute power is virtually free — data movement is the true tax. Accelerating ALUs without spatial data reuse simply amplifies bus contention."
    p_b.font.name = "Segoe UI"
    p_b.font.size = Pt(12)
    p_b.font.bold = True
    p_b.font.color.rgb = RGBColor(224, 242, 254)
    p_b.alignment = PP_ALIGN.CENTER

    # 3 Column Comparison
    col_w = Inches(3.68)
    col_h = Inches(3.9)
    col_y = Inches(3.1)

    pillars = [
        ("The Scalar Bottleneck (MCU)", ACCENT_RED, [
            ("O(N³) Nested Loops", "Sequential scalar execution requires nested C loops for matrix-multiplies."),
            ("Heavy Register Pressure", "Each MAC operation forces 2 loads + 1 multiply + 1 accumulate + 1 store."),
            ("Energy & Cycle Waste", "Up to 80% of execution time and energy is burned fetching operands rather than computing.")
        ]),
        ("The Cloud / GPU Dilemma", ACCENT_AMBER, [
            ("High Throughput", "Capable of teraflops via wide vector pipelines and High Bandwidth Memory (HBM)."),
            ("Prohibitive Power (>50W)", "Thermal and electrical profiles exceed edge sensor and micro-watt constraints."),
            ("Latency & Privacy Risks", "Offloading edge telemetry to the cloud introduces non-deterministic delays and data exposure.")
        ]),
        ("The Domain-Specific Solution", ACCENT_EMERALD, [
            ("Spatial Dataflow (Systolic)", "Operands are passed directly between neighboring Processing Elements (PEs)."),
            ("Decoupled Access-Execute", "DMA engine streams weights into ping-pong SRAM while the array computes continuously."),
            ("Low Power & Determinism", "Zero cache misses on tensor paths, delivering micro-watt efficiency on FPGA logic.")
        ])
    ]

    for i, (title, color, points) in enumerate(pillars):
        px = Inches(0.8 + i * 4.0)
        p_shape = slide2.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, px, col_y, col_w, col_h)
        p_shape.fill.solid()
        p_shape.fill.fore_color.rgb = CARD_BG
        p_shape.line.color.rgb = CARD_BORDER
        p_shape.line.width = Pt(1)

        # Header box
        h_box = slide2.shapes.add_textbox(px + Inches(0.2), col_y + Inches(0.15), col_w - Inches(0.4), Inches(0.4))
        p_th = h_box.text_frame.paragraphs[0]
        p_th.text = title
        p_th.font.name = "Segoe UI"
        p_th.font.size = Pt(13)
        p_th.font.bold = True
        p_th.font.color.rgb = color

        # Points
        tb = slide2.shapes.add_textbox(px + Inches(0.2), col_y + Inches(0.65), col_w - Inches(0.4), col_h - Inches(0.8))
        tf = tb.text_frame
        tf.word_wrap = True
        tf.margin_top = 0
        for j, (head, body) in enumerate(points):
            p_head = tf.paragraphs[0] if j == 0 else tf.add_paragraph()
            p_head.text = "• " + head
            p_head.font.name = "Segoe UI"
            p_head.font.size = Pt(11)
            p_head.font.bold = True
            p_head.font.color.rgb = TEXT_LIGHT
            if j > 0:
                p_head.space_before = Pt(8)

            p_body = tf.add_paragraph()
            p_body.text = body
            p_body.font.name = "Segoe UI"
            p_body.font.size = Pt(10.5)
            p_body.font.color.rgb = TEXT_MUTED
            p_body.space_before = Pt(2)

    # =========================================================================
    # SLIDE 3: Methodology & Experimental Testbed
    # =========================================================================
    slide3 = prs.slides.add_slide(blank_layout)
    set_slide_background(slide3)
    add_header(slide3, "02 • METHODOLOGY & EXPERIMENTAL TESTBED",
               "Three-Tier Architectural Framework",
               "Evaluating compute density vs. memory bandwidth saturation across three concrete silicon regimes")

    cards_arch = [
        ("Baseline A: Pure Software (Scalar)", ACCENT_RED, [
            ("CPU Core", "5-Stage In-Order Pipelined Core (IF, ID, EX, MEM, WB) with hazard forwarding."),
            ("ISA Subset", "RV32IM (Integer + Hardware Multiply/Divide)."),
            ("Memory Architecture", "Unified flat memory addressing; standard memory-mapped SRAM."),
            ("AI Workload Execution", "Quantized INT8 matrix operations executed purely in sequential C software loops."),
            ("Key Characteristic", "Zero hardware spatial acceleration; highly register-file bound.")
        ]),
        ("Baseline B: Cached Core Hierarchy", ACCENT_AMBER, [
            ("Core & Caches", "Same 5-stage CPU augmented with discrete L1 I-Cache & L1 D-Cache."),
            ("L2 Shared Buffer", "Unified L2 Cache implementing MESI protocol coherency."),
            ("Memory Latency Shield", "Caches absorb localized memory access penalties."),
            ("Observed Behavior", "Standard cache lines thrash heavily during dense 2D tensor streaming."),
            ("Key Characteristic", "Illustrates temporal cache limits on high-volume linear algebra data.")
        ]),
        ("Baseline C: Domain-Specific SoC", ACCENT_EMERALD, [
            ("Heterogeneous Fabric", "5-Stage CPU fused with dedicated 16×16 Systolic Array NPU."),
            ("Spatial Parallelism", "256 PEs computing simultaneous MACs per cycle."),
            ("Memory Decoupling", "Dual Ping-Pong SRAM buffers stream weights via AXI4 DMA."),
            ("Interconnect", "Full multi-channel AXI4 Crossbar supporting continuous burst mode."),
            ("Key Characteristic", "Hardware spatial data reuse completely eliminates bus stall cycles.")
        ])
    ]

    card_y3 = Inches(2.2)
    card_h3 = Inches(4.8)

    for i, (title, color, specs) in enumerate(cards_arch):
        cx = Inches(0.8 + i * 4.0)
        c_shape = slide3.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, cx, card_y3, col_w, card_h3)
        c_shape.fill.solid()
        c_shape.fill.fore_color.rgb = CARD_BG
        c_shape.line.color.rgb = CARD_BORDER
        c_shape.line.width = Pt(1)

        # Header box
        h_box = slide3.shapes.add_textbox(cx + Inches(0.2), card_y3 + Inches(0.18), col_w - Inches(0.4), Inches(0.4))
        p_th = h_box.text_frame.paragraphs[0]
        p_th.text = title
        p_th.font.name = "Segoe UI"
        p_th.font.size = Pt(13)
        p_th.font.bold = True
        p_th.font.color.rgb = color

        # Specs
        tb = slide3.shapes.add_textbox(cx + Inches(0.2), card_y3 + Inches(0.7), col_w - Inches(0.4), card_h3 - Inches(0.85))
        tf = tb.text_frame
        tf.word_wrap = True
        tf.margin_top = 0
        for j, (label, val) in enumerate(specs):
            p_lbl = tf.paragraphs[0] if j == 0 else tf.add_paragraph()
            p_lbl.text = "▪ " + label
            p_lbl.font.name = "Segoe UI"
            p_lbl.font.size = Pt(11)
            p_lbl.font.bold = True
            p_lbl.font.color.rgb = TEXT_LIGHT
            if j > 0:
                p_lbl.space_before = Pt(6)

            p_val = tf.add_paragraph()
            p_val.text = val
            p_val.font.name = "Segoe UI"
            p_val.font.size = Pt(10)
            p_val.font.color.rgb = TEXT_MUTED
            p_val.space_before = Pt(2)

    # =========================================================================
    # SLIDE 4: Empirical Findings
    # =========================================================================
    slide4 = prs.slides.add_slide(blank_layout)
    set_slide_background(slide4)
    add_header(slide4, "03 • EMPIRICAL OBSERVATIONS & PHENOMENA",
               "What Real Hardware Verification Revealed",
               "Three pivotal architectural discoveries observed on FPGA silicon")

    findings = [
        ("Finding 1: Amdahl's Law & The Bus Saturation Trap", ACCENT_RED,
         "Observation: Scaling raw compute capacity by 256× caused the hardware to stall >85% of cycles waiting on memory bus handshakes.",
         "Architectural Lesson: Accelerating arithmetic without co-designing memory pipelines simply shifts the system bottleneck directly to the interconnect. High compute density is useless without memory concurrency."),
        
        ("Finding 2: 2D Spatial Data Reuse Kills Register Pressure", ACCENT_CYAN,
         "Observation: Systolic Processing Elements pass activations horizontally and weights vertically to adjacent neighbors every clock cycle.",
         "Architectural Lesson: External memory requests decrease by a factor of N=16. Register file port contention is completely eliminated because operands are consumed directly across the 2D spatial fabric."),
        
        ("Finding 3: Deterministic Ping-Pong Buffers vs. Cache Thrashing", ACCENT_EMERALD,
         "Observation: General-purpose caches experienced constant cache-line thrashing during large multi-dimensional tensor sweeps.",
         "Architectural Lesson: Dual ping-pong scratchpads with DMA background pre-fetching achieved near 100% compute unit utilization, proving that deterministic scratchpads outperform dynamic caches for edge AI.")
    ]

    card_y4 = Inches(2.1)
    card_h4 = Inches(1.55)

    for i, (f_title, f_color, obs, lesson) in enumerate(findings):
        cy = card_y4 + Inches(i * 1.68)
        c_shape = slide4.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, Inches(0.8), cy, Inches(11.733), card_h4)
        c_shape.fill.solid()
        c_shape.fill.fore_color.rgb = CARD_BG
        c_shape.line.color.rgb = f_color
        c_shape.line.width = Pt(1.5)

        tb = slide4.shapes.add_textbox(Inches(1.05), cy + Inches(0.12), Inches(11.2), card_h4 - Inches(0.24))
        tf = tb.text_frame
        tf.word_wrap = True
        tf.margin_top = 0

        p_t = tf.paragraphs[0]
        p_t.text = f_title
        p_t.font.name = "Segoe UI"
        p_t.font.size = Pt(13)
        p_t.font.bold = True
        p_t.font.color.rgb = f_color

        p_obs = tf.add_paragraph()
        p_obs.text = "• " + obs
        p_obs.font.name = "Segoe UI"
        p_obs.font.size = Pt(10.5)
        p_obs.font.color.rgb = TEXT_LIGHT
        p_obs.space_before = Pt(3)

        p_les = tf.add_paragraph()
        p_les.text = "▪ " + lesson
        p_les.font.name = "Segoe UI"
        p_les.font.size = Pt(10.5)
        p_les.font.color.rgb = TEXT_MUTED
        p_les.space_before = Pt(2)

    # =========================================================================
    # SLIDE 5: Trade-Off Analysis & Conclusions
    # =========================================================================
    slide5 = prs.slides.add_slide(blank_layout)
    set_slide_background(slide5)
    add_header(slide5, "04 • TRADE-OFFS & ARCHITECTURAL TAKEAWAYS",
               "Engineering Trade-Offs & Conclusion",
               "Fundamental principles for next-generation edge silicon design")

    # Left Column: The Engineering Trade-Offs
    left_x = Inches(0.8)
    left_w = Inches(5.6)
    box_y = Inches(2.15)
    box_h = Inches(4.8)

    left_shape = slide5.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, left_x, box_y, left_w, box_h)
    left_shape.fill.solid()
    left_shape.fill.fore_color.rgb = CARD_BG
    left_shape.line.color.rgb = CARD_BORDER
    left_shape.line.width = Pt(1)

    tb_left = slide5.shapes.add_textbox(left_x + Inches(0.3), box_y + Inches(0.2), left_w - Inches(0.6), box_h - Inches(0.4))
    tf_l = tb_left.text_frame
    tf_l.word_wrap = True

    p_lh = tf_l.paragraphs[0]
    p_lh.text = "The Silicon & Toolchain Trade-Offs"
    p_lh.font.name = "Segoe UI"
    p_lh.font.size = Pt(14)
    p_lh.font.bold = True
    p_lh.font.color.rgb = ACCENT_AMBER

    trade_offs = [
        ("Silicon Area vs. Energy Efficiency",
         "The 16×16 systolic array and dual-port SRAM buffers consume significant FPGA Logic Elements (LEs). However, energy-per-inference drops by >90% due to near-zero pipeline stalls."),
        ("Interconnect Complexity Cost",
         "A lightweight AXI-Lite bus proved inadequate; sustaining compute required a full multi-channel AXI4 Crossbar with round-robin arbitration to prevent core starvation."),
        ("Toolchain Complexity Shift",
         "Domain-specific accelerators eliminate runtime hardware branch prediction and cache speculation, shifting the burden to Ahead-of-Time (AOT) tiling compilers in software.")
    ]

    for label, desc in trade_offs:
        pl = tf_l.add_paragraph()
        pl.text = "• " + label
        pl.font.name = "Segoe UI"
        pl.font.size = Pt(11)
        pl.font.bold = True
        pl.font.color.rgb = TEXT_LIGHT
        pl.space_before = Pt(10)

        pd = tf_l.add_paragraph()
        pd.text = desc
        pd.font.name = "Segoe UI"
        pd.font.size = Pt(10)
        pd.font.color.rgb = TEXT_MUTED
        pd.space_before = Pt(2)

    # Right Column: The Core Takeaway
    right_x = Inches(6.8)
    right_w = Inches(5.733)

    right_shape = slide5.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, right_x, box_y, right_w, box_h)
    right_shape.fill.solid()
    right_shape.fill.fore_color.rgb = RGBColor(19, 35, 60)
    right_shape.line.color.rgb = ACCENT_CYAN
    right_shape.line.width = Pt(1.5)

    tb_right = slide5.shapes.add_textbox(right_x + Inches(0.35), box_y + Inches(0.25), right_w - Inches(0.7), box_h - Inches(0.5))
    tf_r = tb_right.text_frame
    tf_r.word_wrap = True

    p_rh = tf_r.paragraphs[0]
    p_rh.text = "The Core Architectural Rule"
    p_rh.font.name = "Segoe UI"
    p_rh.font.size = Pt(14)
    p_rh.font.bold = True
    p_rh.font.color.rgb = ACCENT_CYAN

    # Callout Quote
    quote_box = slide5.shapes.add_shape(MSO_SHAPE.ROUNDED_RECTANGLE, right_x + Inches(0.3), box_y + Inches(0.85), right_w - Inches(0.6), Inches(1.1))
    quote_box.fill.solid()
    quote_box.fill.fore_color.rgb = RGBColor(14, 116, 144)
    quote_box.line.color.rgb = RGBColor(103, 232, 249)
    quote_box.line.width = Pt(1)
    tf_q = quote_box.text_frame
    tf_q.vertical_anchor = MSO_ANCHOR.MIDDLE
    p_q = tf_q.paragraphs[0]
    p_q.text = "\"Compute is cheap; data movement is the true tax.\""
    p_q.font.name = "Segoe UI"
    p_q.font.size = Pt(15)
    p_q.font.bold = True
    p_q.font.italic = True
    p_q.font.color.rgb = RGBColor(236, 254, 255)
    p_q.alignment = PP_ALIGN.CENTER

    # Points below quote
    tb_r2 = slide5.shapes.add_textbox(right_x + Inches(0.3), box_y + Inches(2.1), right_w - Inches(0.6), Inches(2.6))
    tf_r2 = tb_r2.text_frame
    tf_r2.word_wrap = True

    takeaways = [
        ("Interconnect-First Mindset",
         "Designing an edge AI accelerator is primarily an interconnect and memory buffering challenge, not an ALU design problem."),
        ("Spatial 2D Reuse is Non-Negotiable",
         "Passing data between neighboring PEs eliminates register file bottlenecks and scales arithmetic intensity linearly with grid dimensions."),
        ("Hardware-Software Co-Design",
         "Custom silicon only achieves peak efficiency when bare-metal drivers, AOT tiling, and bus bandwidth are synchronized.")
    ]

    for j, (h, b) in enumerate(takeaways):
        ph = tf_r2.paragraphs[0] if j == 0 else tf_r2.add_paragraph()
        ph.text = "▪ " + h
        ph.font.name = "Segoe UI"
        ph.font.size = Pt(11)
        ph.font.bold = True
        ph.font.color.rgb = TEXT_LIGHT
        if j > 0:
            ph.space_before = Pt(8)

        pb = tf_r2.add_paragraph()
        pb.text = b
        pb.font.name = "Segoe UI"
        pb.font.size = Pt(10)
        pb.font.color.rgb = TEXT_MUTED
        pb.space_before = Pt(2)

    # Save Presentation
    output_path = os.path.abspath("Edge_AI_Memory_Wall_Case_Study.pptx")
    prs.save(output_path)
    print(f"Presentation saved successfully to: {output_path}")

if __name__ == "__main__":
    create_presentation()
