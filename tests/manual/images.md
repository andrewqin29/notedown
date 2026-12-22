# Images checklist

Open this note in Ghostty (or kitty) and check each item. The automated tests can't see images. The checks are in
`>> note` blocks; the cases follow them.

## Headings

>> note
The two headings above and below are images: # 1.5 times the text's size, ## 1.25 times, each two rows tall, in their heading colors. Rest the cursor on a heading and it shows as text; hold j past it and nothing moves. Make the window narrow: a long heading wraps onto more rows instead of shrinking.

Edit the heading below in insert mode: it stays text as you type, with no image flashing over it, and becomes an image again once the cursor leaves its line.
<<

## A section heading long enough to wrap when the window is made narrow

## Formulas

>> latex
x^2 = y^3
\sum_{i=1}^{n} i \leq \frac{n^2}{2}
<<

>> note
The block above shows two typeset formulas in white, one per line, centered, with no >> showing to their left. With the cursor in the block, its LaTeX shows instead. Inline math is typeset within the line: $e^{i\pi} + 1 = 0$.
<<

## Diagrams

>> mermaid
graph LR
  source --> compiler --> program
<<

>> note
The diagram above is centered, in white on black, at most 20 rows tall and 80% of the window's width.
<<

>> tikz
\node[draw, circle] (a) {$S_3$};
\node[draw, circle, below=of a] (b) {$A_3$};

\draw[->] (a) -- (b);
<<

>> tikz
\node (a) {$S_3$}; \nonsense
<<

>> note
Of the two drawings above, the first shows as an image in white. The second has an error, so it shows as typed.
<<

## Videos

>> video loop
clip.mp4
<<

>> note
The video above shows its first frame. With the cursor on it, `<Space>` plays it and pauses it, and its text shows above it at once, without anything moving. It repeats without a gap, and waits while it's scrolled off the screen.
<<

>> video loop
sound.mp4
<<

>> note
This one flashes and beeps once a second, together: also after pausing, when it repeats after 10 seconds, and with Bluetooth headphones. Pausing, or scrolling it off the screen, silences it at once. With `mute` after `loop` it's silent.
<<

## Pictures

![a test picture](picture.png)

>> note
The picture above is centered, with "a test picture" under it as a dim, italic caption. With the cursor on its line, the line shows as typed and the picture and caption stay, just below it.
<<

## Resizing

>> note
Open another window beside this one, then close it: every image comes back, re-centered, within about a second.
<<

## Reading mode

>> note
Run :read. Every image stays shown, the one on the cursor's line too. Esc leaves reading mode.
<<
