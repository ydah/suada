# Motion acceptance scenes

The public presentation [正規表現で電卓を作る](https://cp-20.github.io/regex-calc/) illustrates how motion explains changes to an expression. The examples below use original slide text. The hash numbers identify scenes in the reference presentation; Suada uses a slide key and a step number.

| Scene | What the audience should see | How to verify |
| --- | --- | --- |
| Heading moves up | The heading moves from the middle to the top as space opens below it. | Its identity persists while its position changes. |
| List gains a row | Existing items move into position; the new row fades in afterwards. | Advance once and watch the old rows before the entry. |
| Expression loses an operator (30–33) | Some symbols fade and the surviving characters close the gap. | A surviving character keeps its key. Deleted characters vanish at the end. |
| A result appears below its input (43–46) | The result starts at the part of the expression that produced it. | The result starts at its source even though its final line is lower. |
| Result becomes the next input (55–60) | The line previously shown as output moves into the input position. | Track the same result through two advances. |
| Background changes size | The code plate grows or shrinks as the text moves. | Text keeps its proportions while the plate changes width. |
| A marker draws across adjacent glyphs | One band extends under a run of characters. | Look for one contiguous mark per line, including in print. |
| Explanation follows its target (37, 44) | A callout sits next to the operation it describes after the target moves. | Its final position follows the target, including after resize. |
| Closing title changes tense (63–64) | The original word is struck through; the replacement rises alongside it. | Check order, final wording and absence of transient copies after rapid navigation. |
| Automatic intermediate step | A short pause advances the explanation without a second key press. | After it plays, go back once and check the previous manual state. |
| Persistent label | A label present in multiple layouts continues across a slide boundary. | Its key stays the same on a morph transition. |
| Reduced motion | The same final content and annotations appear immediately. | Emulate reduced motion; the slide should have no active transitions. |

Run `bundle exec exe/suada preview spec/fixtures/decks/motion/deck.md` from the repository to try the [example deck](../spec/fixtures/decks/motion/deck.md). Go back from the last state, press the arrow key several times quickly and open a middle state directly. Only the destination state should stay on screen. The presentation's timing is a visual reference; Suada's theme defines its own durations.
