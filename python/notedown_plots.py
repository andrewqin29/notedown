"""The matplotlib backend for code that runs in a note (see lua/notedown/plots.lua).

plt.show() saves every open figure as a picture, which the note then shows.
"""

import os
import sys

from matplotlib import rcParams
from matplotlib._pylab_helpers import Gcf
from matplotlib.backend_bases import FigureManagerBase
from matplotlib.backends.backend_agg import FigureCanvasAgg

saved = 0


def save(figure):
    global saved
    folder = os.environ.get("NOTEDOWN_PLOTS")
    if not folder:
        return
    saved += 1
    # Sharp on screens with small pixels too.
    figure.savefig(
        os.path.join(folder, "figure-%04d.png" % saved),
        dpi=max(figure.dpi, 200),
        bbox_inches=rcParams["savefig.bbox"] or "tight",
    )


class FigureManager(FigureManagerBase):
    def show(self):  # fig.show()
        save(self.canvas.figure)


class FigureCanvas(FigureCanvasAgg):
    manager_class = FigureManager


def new_figure_manager_given_figure(num, figure):
    return FigureManager(FigureCanvas(figure), num)


def new_figure_manager(num, *args, FigureClass=None, **kwargs):
    from matplotlib.figure import Figure

    return new_figure_manager_given_figure(num, (FigureClass or Figure)(*args, **kwargs))


def show(*args, **kwargs):  # plt.show()
    # What was printed before should be in the output even if saving fails.
    sys.stdout.flush()
    for manager in Gcf.get_all_fig_managers():
        save(manager.canvas.figure)
    Gcf.destroy_all()
