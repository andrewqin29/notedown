"""The animations in rings.nd.

    manim -qm rings.py Clock Gauss Evaluate Fractions
"""
from manim import *

# From yellow to red, on white and grays.
YELLOW_, AMBER, ORANGE_, RED_ = (ManimColor(c) for c in ("#FFD866", "#FFA62B", "#F9702E", "#D7263D"))
DIM = ManimColor("#5A5A5A")
WARM = color_gradient([YELLOW_, AMBER, ORANGE_, RED_], 7)


def glow(point, color, radius=0.1):
    halo = [Dot(point, radius * s, color=color, fill_opacity=o) for s, o in ((2.6, 0.08), (1.8, 0.16))]
    return VGroup(*halo, Dot(point, radius, color=color))


class Clock(Scene):
    """Z_12 multiplied by 5, which shuffles it, and by 4, which piles it up."""

    def construct(self):
        self.camera.background_color = BLACK
        n, radius = 12, 2.0

        def tint(x):
            return WARM[min(x, n - x)]

        def spot(x, r=radius):
            a = PI / 2 - TAU * x / n
            return r * np.array([np.cos(a), np.sin(a), 0])

        faces, moves, names, ends = VGroup(), [], VGroup(), VGroup()
        for by, side, end in ((5, LEFT, r"5 \cdot 5 = 1"), (4, RIGHT, r"4 \cdot 3 = 0")):
            middle = side * 3.3
            faces.add(Circle(radius, color=DIM, stroke_width=2).move_to(middle))
            faces.add(*[MathTex(str(x), font_size=30, color=GRAY_B).move_to(middle + spot(x, radius + 0.42)) for x in range(n)])
            names.add(MathTex(rf"x \mapsto {by}x", font_size=44).move_to(middle + UP * 3.15))
            ends.add(MathTex(end, font_size=40, color=AMBER).move_to(middle + DOWN * 3.15))
            landed = {}
            for x in range(n):
                to = by * x % n
                deep = landed.get(to, 0)
                landed[to] = deep + 1
                moves.append((glow(middle + spot(x), tint(x)), middle + spot(to, radius - 0.33 * deep)))
        dots = VGroup(*[d for d, _ in moves])
        self.play(FadeIn(faces), LaggedStart(*[FadeIn(d, scale=0.4) for d in dots], lag_ratio=0.03), run_time=1.4)
        self.play(FadeIn(names), run_time=0.6)
        self.wait(0.4)
        trails = VGroup(*[Line(d.get_center(), to, color=d[2].get_color(), stroke_width=2, stroke_opacity=0.35) for d, to in moves])
        self.play(*[d.animate.move_to(to) for d, to in moves], *[Create(t) for t in trails], run_time=3, rate_func=smooth)
        self.play(FadeIn(ends, shift=UP * 0.15), run_time=0.7)
        self.wait(2.6)
        self.play(FadeOut(VGroup(faces, names, ends, trails, dots)), run_time=0.8)
        self.wait(0.2)


class Gauss(Scene):
    """Z[i] modulo 2 + i: five cosets, folded onto one tile."""

    def construct(self):
        self.camera.background_color = BLACK
        colors = [WHITE, YELLOW_, AMBER, ORANGE_, RED_]
        unit, center = 0.78, (2 + 1j) * (1 + 1j) / 2

        def at(z, scale=unit):
            w = z - center
            return scale * np.array([w.real, w.imag, 0])

        def rep(z):
            w = z / (2 + 1j)
            w = complex(np.floor(w.real + 1e-9), np.floor(w.imag + 1e-9))
            return z - w * (2 + 1j)

        points = [complex(a, b) for a in range(-9, 12) for b in range(-5, 8)]
        points = [z for z in points if abs(at(z)[0]) < 7.3 and abs(at(z)[1]) < 4.2]
        coset = {z: int(z.real - 2 * z.imag) % 5 for z in points}
        dots = {z: Dot(at(z), 0.07, color=DIM) for z in points}
        self.play(LaggedStart(*[FadeIn(dots[z], scale=0.3) for z in sorted(points, key=abs)], lag_ratio=0.006), run_time=1.2)
        ways = [(2 + 1j, -1 + 2j), (-1 + 2j, 2 + 1j)]
        grid = VGroup(*[Line(at(k * across - 9 * along), at(k * across + 9 * along), color=GRAY, stroke_width=1.5, stroke_opacity=0.6)
                        for along, across in ways for k in range(-8, 10)])
        self.play(FadeIn(grid), *[dots[z].animate.set_color(WHITE).scale(1.5) for z in points if coset[z] == 0], run_time=1.2)
        self.wait(0.5)
        for c in range(1, 5):
            self.play(*[dots[z].animate.set_color(colors[c]).scale(1.5) for z in points if coset[z] == c], run_time=0.5)
        self.wait(0.6)
        tile = Polygon(*[at(z) for z in (0, 2 + 1j, 1 + 3j, -1 + 2j)], color=WHITE, stroke_width=4)
        self.play(Create(tile), run_time=0.7)
        self.play(*[dots[z].animate.move_to(at(rep(z))) for z in points], grid.animate.set_opacity(0), run_time=2.6, rate_func=smooth)
        five = {coset[z]: z for z in points if rep(z) == z}
        kept = VGroup(*[glow(at(five[c]), colors[c], 0.105) for c in range(5)])
        self.remove(*dots.values())
        self.add(kept)
        big = 1.9
        self.play(tile.animate.scale(big, about_point=ORIGIN), *[kept[c].animate.move_to(at(five[c]) * big) for c in range(5)], run_time=0.9)
        labels = VGroup(*[MathTex(str(c), font_size=46, color=colors[c]).move_to(at(five[c]) * big + (0.42 * DOWN if c == 0 else 0.42 * RIGHT)) for c in range(5)])
        name = MathTex(r"\mathbb{Z}[i] / I \cong \mathbb{Z}_5", font_size=52).move_to(RIGHT * 4.6)
        self.play(FadeIn(labels), FadeIn(name), run_time=0.7)
        self.wait(2.4)
        self.play(FadeOut(VGroup(tile, kept, labels, name)), run_time=0.8)
        self.wait(0.2)


class Evaluate(Scene):
    """Functions sorted by their value at r: each family is a coset, and becomes a number."""

    def construct(self):
        self.camera.background_color = BLACK
        r, up = -1.2, 1.35
        wiggles = [((0.75, 0.5), (0.25, 1.7)), ((-0.6, 0.8), (0.3, 1.3)), ((0.45, 1.25), (-0.5, 0.4)), ((-0.85, 0.42), (-0.2, 2.0))]
        families = [(1, YELLOW_), (0, ORANGE_), (-1, RED_)]
        axis = Line(LEFT * 6.6, RIGHT * 6.6, color=DIM, stroke_width=2)
        curves, colored = [], []
        for value, color in families:
            for j, parts in enumerate(wiggles):
                bend = 1 + 0.18 * value * (-1) ** j

                def f(x, value=value, parts=parts, bend=bend):
                    return value * up + sum(a * bend * np.sin(w * (2 - bend) * (x - r)) for a, w in parts)

                curves.append(FunctionGraph(f, x_range=[-6.6, 6.6, 0.05], color=GRAY, stroke_width=2.5, stroke_opacity=0.8))
                colored.append(color)
        self.play(FadeIn(axis), LaggedStart(*[Create(c) for c in curves], lag_ratio=0.05), run_time=2)
        line = DashedLine(np.array([r, -3.3, 0]), np.array([r, 3.3, 0]), color=WHITE, stroke_width=2.5)
        name = MathTex("r", font_size=44).next_to(line, DOWN, buff=0.12)
        self.play(Create(line), FadeIn(name), run_time=0.8)
        beads = VGroup(*[glow(np.array([r, v * up, 0]), c, 0.11) for v, c in families])
        self.play(FadeIn(beads, scale=0.4), *[c.animate.set_stroke(color, opacity=0.95) for c, color in zip(curves, colored)], run_time=1)
        self.wait(1.2)
        others = [c for c, color in zip(curves, colored) if color != ORANGE_]
        kernel = MathTex(r"f(r) = 0", font_size=44, color=ORANGE_).move_to(RIGHT * 5.2 + UP * 3.2)
        self.play(*[c.animate.set_stroke(opacity=0.13) for c in others], FadeIn(kernel), run_time=0.8)
        self.wait(1.3)
        self.play(*[c.animate.set_stroke(opacity=0.95) for c in others], FadeOut(kernel), run_time=0.6)
        values = VGroup(*[MathTex(str(v), font_size=46, color=c).move_to([r + 0.55, v * up, 0]) for v, c in families])
        solid = Line(line.get_start(), line.get_end(), color=WHITE, stroke_width=2.5)
        reals = MathTex(r"\mathbb{R}", font_size=48).next_to(solid, UP, buff=0.12)
        self.play(*[c.animate.scale(0.001, about_point=np.array([r, families[i // 4][0] * up, 0])).set_stroke(opacity=0) for i, c in enumerate(curves)],
                  FadeOut(axis), run_time=1.8, rate_func=smooth)
        self.play(FadeIn(solid), FadeOut(line), FadeOut(name), FadeIn(values), FadeIn(reals), run_time=0.7)
        self.wait(1.8)
        self.play(FadeOut(VGroup(solid, beads, values, reals)), run_time=0.8)
        self.wait(0.2)


class Fractions(Scene):
    """Pairs (a, b), b across and a up: equal fractions are on one line through the origin."""

    def construct(self):
        self.camera.background_color = BLACK
        unit, corner = 0.7, np.array([-6.1, -3.2, 0])

        def at(b, a):
            return corner + unit * np.array([b, a, 0])

        dots = {(b, a): Dot(at(b, a), 0.055, color=GRAY) for b in range(1, 10) for a in range(0, 10)}
        axes = VGroup(Arrow(at(0, 0), at(10, 0), buff=0, color=DIM, stroke_width=2, tip_length=0.18),
                      Arrow(at(0, 0), at(0, 9.7), buff=0, color=DIM, stroke_width=2, tip_length=0.18))
        names = VGroup(MathTex("b", font_size=40).next_to(axes[0], RIGHT, buff=0.12), MathTex("a", font_size=40).next_to(axes[1], LEFT, buff=0.12))
        self.play(FadeIn(axes), FadeIn(names), LaggedStart(*[FadeIn(d, scale=0.3) for d in dots.values()], lag_ratio=0.01), run_time=1.3)
        angle = ValueTracker(0.0)
        color = [WHITE]

        def ray():
            t = angle.get_value()
            way = np.array([np.cos(t), np.sin(t)])
            reach = min(9.6 / max(way[0], 1e-6), 9.4 / max(way[1], 1e-6))
            return Line(at(0, 0), at(*(way * reach)), color=color[0], stroke_width=4)

        line = always_redraw(ray)
        self.add(line)
        said = VGroup()
        for row, (a, b, tint) in enumerate(((1, 2, YELLOW_), (2, 3, AMBER), (1, 1, ORANGE_), (3, 2, RED_))):
            self.play(angle.animate.set_value(np.arctan2(a, b)), run_time=0.9, rate_func=smooth)
            color[0] = tint
            hits = [(k * b, k * a) for k in range(1, 10) if (k * b, k * a) in dots]
            shown = hits[:3]
            tex = " = ".join(rf"\frac{{{y}}}{{{x}}}" for x, y in shown) + r" = \cdots"
            words = MathTex(tex, font_size=44, color=tint).move_to([2.7, 2.35 - 1.45 * row, 0], aligned_edge=LEFT)
            keep = Line(at(0, 0), line.get_end(), color=tint, stroke_width=2, stroke_opacity=0.45)
            self.add(keep)
            said.add(words, keep)
            self.play(*[dots[h].animate.set_color(tint).scale(2) for h in hits],
                      FadeIn(words, shift=RIGHT * 0.15), run_time=0.7)
            self.wait(0.55)
        line.clear_updaters()
        self.play(FadeOut(line), run_time=0.3)
        self.wait(2)
        self.play(FadeOut(VGroup(axes, names, said, *dots.values())), run_time=0.8)
        self.wait(0.2)
