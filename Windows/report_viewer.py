"""Report generation (PDF + one PNG per page via matplotlib) and a native tkinter viewer with zoom.

NATIVE UI REQUIREMENT: ttk widgets, 'vista' theme on Windows, Segoe UI, system colours, DPI aware.
Zoom: +/-/100%/Fit buttons, Ctrl+mouse wheel, Ctrl+= / Ctrl+-. Uses Pillow to resize if installed,
otherwise tk PhotoImage zoom/subsample (integer factors only, so zoom levels are approximated).
"""
import os
from zoom_state import ZoomState, scaled_size, tk_zoom_factors

def generate_report(rows, out_dir, draw_chart, rows_per_page=10):
    """Write report.pdf plus page-1.png, page-2.png... Returns (pdf_path, [png paths])."""
    import matplotlib
    from matplotlib.figure import Figure
    from matplotlib.backends.backend_pdf import PdfPages
    os.makedirs(out_dir, exist_ok=True)
    pdf_path = os.path.join(out_dir, 'report.pdf')
    pages = [rows[i:i + rows_per_page] for i in range(0, len(rows), rows_per_page)] or [[]]
    pngs = []
    with PdfPages(pdf_path) as pdf:
        for n, chunk in enumerate(pages, 1):
            fig = Figure(figsize=(11.69, 8.27), dpi=100)   # A4 landscape
            draw_chart(fig.add_subplot(111), chunk)
            fig.tight_layout()
            pdf.savefig(fig)
            p = os.path.join(out_dir, 'page-%d.png' % n)
            fig.savefig(p)
            pngs.append(p)
    return pdf_path, pngs

class ReportViewer:
    def __init__(self, master, png_paths):
        import tkinter as tk
        from tkinter import ttk
        self.tk = tk
        self.win = tk.Toplevel(master)
        self.win.title('รายงาน — Omron BP')
        self.win.geometry('1000x700')
        self.paths, self.page, self.zoom = png_paths, 0, ZoomState()
        bar = ttk.Frame(self.win, padding=6); bar.pack(fill='x')
        for txt, cmd in (('−', self.zoom_out), ('+', self.zoom_in), ('100%', self.reset), ('Fit', self.fit),
                         ('◀', lambda: self.go(-1)), ('▶', lambda: self.go(1))):
            ttk.Button(bar, text=txt, width=5, command=cmd).pack(side='left', padx=2)
        self.label = ttk.Label(bar, text=''); self.label.pack(side='left', padx=8)
        frm = ttk.Frame(self.win); frm.pack(fill='both', expand=True)
        self.canvas = tk.Canvas(frm, background='SystemButtonFace' if os.name == 'nt' else '#ddd', highlightthickness=0)
        vs = ttk.Scrollbar(frm, orient='vertical', command=self.canvas.yview)
        hs = ttk.Scrollbar(frm, orient='horizontal', command=self.canvas.xview)
        self.canvas.configure(yscrollcommand=vs.set, xscrollcommand=hs.set)
        vs.pack(side='right', fill='y'); hs.pack(side='bottom', fill='x'); self.canvas.pack(fill='both', expand=True)
        self.win.bind('<Control-MouseWheel>', lambda e: self.zoom_in() if e.delta > 0 else self.zoom_out())
        for k in ('<Control-equal>', '<Control-plus>'): self.win.bind(k, lambda e: self.zoom_in())
        self.win.bind('<Control-minus>', lambda e: self.zoom_out())
        self.win.bind('<Control-0>', lambda e: self.reset())
        self.render()

    def zoom_in(self): self.zoom.zoom_in(); self.render()
    def zoom_out(self): self.zoom.zoom_out(); self.render()
    def reset(self): self.zoom.reset(); self.render()
    def go(self, d):
        self.page = max(0, min(len(self.paths) - 1, self.page + d)); self.render()
    def fit(self):
        w, _ = self._orig_size()
        self.zoom.fit_width(w, self.canvas.winfo_width() or 1000, margin=10); self.render()

    def _orig_size(self):
        return self.tk.PhotoImage(file=self.paths[self.page]).width(), self.tk.PhotoImage(file=self.paths[self.page]).height()

    def render(self):
        path = self.paths[self.page]
        try:
            from PIL import Image, ImageTk
            im = Image.open(path)
            im = im.resize(scaled_size(im.width, im.height, self.zoom.zoom), Image.LANCZOS)
            self.img = ImageTk.PhotoImage(im)
        except ImportError:
            z, s = tk_zoom_factors(self.zoom.zoom)
            img = self.tk.PhotoImage(file=path)
            self.img = img.zoom(z, z).subsample(s, s) if (z, s) != (1, 1) else img
        self.canvas.delete('all')
        self.canvas.create_image(0, 0, image=self.img, anchor='nw')
        self.canvas.configure(scrollregion=(0, 0, self.img.width(), self.img.height()))
        self.label.config(text='%d%%   หน้า %d/%d' % (self.zoom.percent, self.page + 1, len(self.paths)))
