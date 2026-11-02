"""Pure zoom model shared by the report viewers (same math in Swift ZoomState and Android plan)."""
MIN_ZOOM, MAX_ZOOM, STEP = 0.25, 4.0, 1.25

def clamp(z):
    return max(MIN_ZOOM, min(MAX_ZOOM, z))

class ZoomState:
    def __init__(self, zoom=1.0):
        self.zoom = clamp(zoom)
    def zoom_in(self):
        self.zoom = clamp(round(self.zoom * STEP, 6)); return self.zoom
    def zoom_out(self):
        self.zoom = clamp(round(self.zoom / STEP, 6)); return self.zoom
    def reset(self):
        self.zoom = 1.0; return self.zoom
    def fit_width(self, content_w, viewport_w, margin=0):
        if content_w <= 0: return self.zoom
        self.zoom = clamp((viewport_w - 2 * margin) / content_w); return self.zoom
    @property
    def percent(self):
        return int(round(self.zoom * 100))

def scaled_size(w, h, zoom):
    return max(1, int(round(w * zoom))), max(1, int(round(h * zoom)))

def tk_zoom_factors(zoom, max_den=8):
    """Without Pillow, tk PhotoImage only supports integer zoom/subsample.
    Returns (zoom_int, subsample_int) whose ratio best approximates `zoom` (denominator <= max_den)."""
    best = (1, 1)
    for den in range(1, max_den + 1):
        num = max(1, round(zoom * den))
        if abs(num / den - zoom) < abs(best[0] / best[1] - zoom):
            best = (num, den)
    return best
