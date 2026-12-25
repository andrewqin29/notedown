"""The animations in hack.nd.

    manim -qm hack.py Wheel Ripple Cycle
"""
from manim import *

# From mint to violet, on white and grays.
MINT, SKY, BLUE_, VIOLET = (ManimColor(c) for c in ("#9FF0DC", "#62CBF5", "#5A8CFF", "#B58CFF"))
DIM = ManimColor("#5A5A5A")
MONO = "JetBrainsMono Nerd Font"


def glow(point, color, radius=0.1):
    halo = [Dot(point, radius * s, color=color, fill_opacity=o) for s, o in ((2.6, 0.08), (1.8, 0.16))]
    return VGroup(*halo, Dot(point, radius, color=color))


def code(text, size=24, color=WHITE):
    return Text(text, font=MONO, font_size=size, color=color)


class Wheel(Scene):
    """The 4-bit words on a circle: adding is turning, whatever the words stand for."""

    def construct(self):
        self.camera.background_color = BLACK
        middle, radius = LEFT * 2.6, 2.35

        def spot(k, r=radius):
            a = PI / 2 - TAU * k / 16
            return middle + r * np.array([np.cos(a), np.sin(a), 0])

        def tint(k):
            return MINT if k < 8 else BLUE_

        ring = Circle(radius, color=DIM, stroke_width=2).move_to(middle)
        dots = VGroup(*[Dot(spot(k), 0.075, color=tint(k)) for k in range(16)])
        words = VGroup(*[code(f"{k:04b}", 17, GRAY_B).move_to(spot(k, radius - 0.5)) for k in range(16)])
        values = VGroup(*[MathTex(str(k if k < 8 else k - 16), font_size=36, color=tint(k)).move_to(spot(k, radius + 0.42)) for k in range(16)])
        self.play(Create(ring), LaggedStart(*[FadeIn(VGroup(d, w)) for d, w in zip(dots, words)], lag_ratio=0.05), run_time=1.3)
        self.play(LaggedStart(*[FadeIn(v, scale=0.6) for v in values], lag_ratio=0.04), run_time=0.9)
        self.wait(0.3)
        for row, (x, by, tex, ends, color) in enumerate((
                (6, 13, r"6 + (-3)", "= 3", SKY),
                (5, 6, r"5 + 6", r"= -5\,?", VIOLET))):
            top = UP * (1.7 - 3.1 * row)
            sums = MathTex(tex, font_size=50).move_to(RIGHT * 3.6 + top)
            turn = code(f"{x:04b} + {by:04b}", 24, GRAY_B).next_to(sums, DOWN, buff=0.28)
            bead = glow(spot(x), WHITE, 0.12)
            self.play(FadeIn(sums), FadeIn(turn), FadeIn(bead, scale=0.4), run_time=0.6)
            angle = ValueTracker(0)
            arc = always_redraw(lambda: Arc(radius, PI / 2 - TAU * x / 16, -TAU * angle.get_value() / 16 - 1e-4,
                                            arc_center=middle, color=color, stroke_width=7))
            bead.add_updater(lambda b: b.move_to(spot(x + angle.get_value())))
            self.add(arc, bead)
            self.play(angle.animate.set_value(by), run_time=2.1, rate_func=smooth)
            answer = MathTex(ends, font_size=50, color=color).next_to(turn, DOWN, buff=0.28)
            note = "past 1111, the carry is dropped" if row == 0 else "two positives, a negative sum"
            told = Text(note, font="Inter", font_size=20, color=GRAY_B).next_to(answer, DOWN, buff=0.25)
            self.play(FadeIn(answer, shift=UP * 0.12), FadeIn(told), run_time=0.6)
            self.wait(1.4)
            arc.clear_updaters()
            bead.clear_updaters()
            self.play(FadeOut(arc), FadeOut(bead), run_time=0.4)
        self.wait(0.8)
        self.play(*[FadeOut(m) for m in self.mobjects], run_time=0.7)
        self.wait(0.2)


class Ripple(Scene):
    """An 8-bit ripple-carry adder: the carry goes through the full adders one at a time."""

    def construct(self):
        self.camera.background_color = BLACK
        x, y, n, wide = 0b00101101, 0b00010011, 8, 1.42

        def at(i, h=0.0):
            return np.array([(3.5 - i) * wide + 0.35, h, 0])

        def bit(value, k):
            return MathTex(str(value >> k & 1), font_size=46)

        boxes = VGroup(*[RoundedRectangle(corner_radius=0.12, width=0.95, height=0.95, color=GRAY, stroke_width=2.5).move_to(at(i)) for i in range(n)])
        names = VGroup(*[MathTex(r"+", font_size=40, color=GRAY).move_to(at(i)) for i in range(n)])
        ins = VGroup(*[VGroup(bit(x, i).move_to(at(i, 2.35)), bit(y, i).move_to(at(i, 1.6))) for i in range(n)])
        lines = VGroup(*[Line(at(i, 1.25), at(i, 0.48), color=DIM, stroke_width=2) for i in range(n)],
                       *[Line(at(i, -0.48), at(i, -1.2), color=DIM, stroke_width=2) for i in range(n)],
                       *[Line(at(i) + LEFT * 0.475, at(i + 1) + RIGHT * 0.475, color=DIM, stroke_width=2) for i in range(n - 1)])
        heads = VGroup(*[MathTex(s, font_size=42, color=GRAY_B).move_to([-6.35, h, 0]) for s, h in (("x", 2.35), ("y", 1.6), ("x+y", -1.6))])
        self.play(FadeIn(boxes), FadeIn(names), FadeIn(lines), FadeIn(heads), LaggedStart(*[FadeIn(b) for b in ins], lag_ratio=0.06), run_time=1.2)
        time = MathTex("t = 0", font_size=42, color=GRAY_B).move_to([0, -2.9, 0])
        self.play(FadeIn(time), run_time=0.4)
        carry, sums = 0, VGroup()
        for i in range(n):
            total = (x >> i & 1) + (y >> i & 1) + carry
            color = BLUE_ if carry else MINT
            now = MathTex(f"t = {i + 1}", font_size=42, color=GRAY_B).move_to(time)
            out = MathTex(str(total & 1), font_size=46, color=color).move_to(at(i, -1.6))
            self.play(boxes[i].animate.set_stroke(color, width=4).set_fill(color, opacity=0.18), names[i].animate.set_color(color),
                      FadeIn(out, shift=DOWN * 0.3), run_time=0.36)
            self.remove(time)
            time = now
            self.add(time)
            sums.add(out)
            carry = total >> 1
            if i < n - 1 and carry:
                dot = glow(at(i) + LEFT * 0.475, BLUE_, 0.09)
                one = MathTex("1", font_size=30, color=BLUE_).move_to((at(i) + at(i + 1)) / 2 + UP * 0.32)
                self.play(dot.animate.move_to(at(i + 1) + RIGHT * 0.475), FadeIn(one), run_time=0.36, rate_func=linear)
                self.play(FadeOut(dot), run_time=0.08)
                sums.add(one)
            else:
                self.wait(0.2)
        told = MathTex(f"{x} + {y} = {x + y}", font_size=46, color=SKY).move_to(time)
        self.play(FadeOut(time), FadeIn(told), run_time=0.6)
        self.wait(2)
        self.play(*[FadeOut(m) for m in self.mobjects], run_time=0.7)
        self.wait(0.2)


class Cycle(Scene):
    """The machine of hack.nd adding 3 + 2 + 1: an instruction each cycle."""

    PROGRAM = ["@0", "D=M", "@1", "M=D+M", "@0", "MD=M-1", "@2", "D;JGT"]

    def construct(self):
        self.camera.background_color = BLACK
        size = 27

        def row(i):
            return UP * (2.35 - 0.67 * i)

        lines = VGroup()
        for i, text in enumerate(self.PROGRAM):
            number = code(str(i), 20, DIM).move_to(LEFT * 6.2 + row(i))
            # (centered by a bar as tall as any letter, so that the rows are even)
            words = code("|" + text, size)
            words.shift(LEFT * 5.8 + row(i) - words[0].get_center())
            lines.add(VGroup(number, words[1:]))
        head = Text("program", font="Inter", font_size=22, color=GRAY_B).move_to(LEFT * 4.9 + UP * 3.2)

        def cell(name, middle, color):
            box = RoundedRectangle(corner_radius=0.12, width=1.7, height=0.95, color=color, stroke_width=2.5).move_to(middle)
            return VGroup(box, code(name, 24, color).next_to(box, LEFT, buff=0.25))

        places = {"PC": RIGHT * 0.2 + UP * 2.0, "A": RIGHT * 0.2 + UP * 0.35, "D": RIGHT * 0.2 + DOWN * 1.3,
                  0: RIGHT * 4.9 + UP * 1.2, 1: RIGHT * 4.9 + DOWN * 0.45}
        cells = VGroup(*[cell(k if isinstance(k, str) else f"M[{k}]", v, GRAY if isinstance(k, str) else DIM) for k, v in places.items()])
        heads = VGroup(head, Text("registers", font="Inter", font_size=22, color=GRAY_B).move_to(RIGHT * 0.2 + UP * 3.2),
                       Text("memory", font="Inter", font_size=22, color=GRAY_B).move_to(RIGHT * 4.9 + UP * 3.2))
        state = {"PC": 0, "A": 0, "D": 0, 0: 3, 1: 0}
        shown = {k: code(str(v), size).move_to(places[k]) for k, v in state.items()}
        bar = RoundedRectangle(corner_radius=0.1, width=3.3, height=0.58, stroke_width=0, fill_color=BLUE_, fill_opacity=0.35).move_to(LEFT * 4.9 + row(0))
        clock = code("cycle 0", 22, GRAY_B).move_to(RIGHT * 2.5 + DOWN * 3.1)
        self.play(FadeIn(lines), FadeIn(heads), FadeIn(cells), FadeIn(clock), *[FadeIn(s) for s in shown.values()], run_time=1)
        self.play(FadeIn(bar), run_time=0.4)

        for cycle in range(1, 21):
            text, new = self.PROGRAM[state["PC"]], {}
            step = 0.62 if cycle <= 8 else 0.3
            new["PC"] = state["PC"] + 1
            if text[0] == "@":
                new["A"] = int(text[1:])
            elif text == "D=M":
                new["D"] = state[state["A"]]
            elif text == "M=D+M":
                new[state["A"]] = state["D"] + state[state["A"]]
            elif text == "MD=M-1":
                new["D"] = new[state["A"]] = state[state["A"]] - 1
            elif state["D"] > 0:
                new["PC"] = state["A"]
            plays = []
            for k, v in new.items():
                hot = MINT if k == "PC" else (SKY if isinstance(k, str) else BLUE_)
                fresh = code(str(v), size, hot).move_to(places[k])
                plays += [FadeOut(shown[k], shift=UP * 0.25), FadeIn(fresh, shift=UP * 0.25)]
                shown[k] = fresh
            state.update(new)
            later = code(f"cycle {cycle}", 22, GRAY_B).move_to(clock)
            self.remove(clock)
            clock = later
            self.add(clock)
            if state["PC"] < 8:
                plays.append(bar.animate.move_to(LEFT * 4.9 + row(state["PC"])))
            else:
                plays.append(FadeOut(bar))
            self.play(*plays, run_time=step * 0.6)
            self.wait(step * 0.4)
            for k in new:
                shown[k].set_color(WHITE)
        ring = SurroundingRectangle(cells[4][0], color=SKY, buff=0.1, corner_radius=0.16, stroke_width=4)
        told = MathTex("3 + 2 + 1 = 6", font_size=44, color=SKY).move_to(RIGHT * 4.6 + DOWN * 1.75)
        self.play(Create(ring), FadeIn(told), run_time=0.6)
        self.wait(1.8)
        self.play(*[FadeOut(m) for m in self.mobjects], run_time=0.7)
        self.wait(0.2)
