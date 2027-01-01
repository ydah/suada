# Standard components

These components work with the default slide layout. Copy an example into `deck.md` and run `suada preview deck.md`. `suada explain bars` prints the section about `bars` in the terminal. To match the previews, save the [demo stylesheet](https://ydah.github.io/suada/reference/slides.css) as `css/slides.css` in a new project. A local template in `components/` takes precedence over a built-in component with the same name.

Branch, Shortcuts, Anatomy, Sequence, Waterfall and Breakdown require Suada 1.2 or later. Agenda requires Suada 1.14 or later. Line requires Suada 1.21 or later. Grouped bars, and `active` for Bars, Line and Breakdown, require Suada 1.22 or later. Stacked bars require Suada 1.37 or later. Frames in a flowchart require Suada 1.38 or later.

## Compare

Give each side a heading followed by its content. The second heading starts the right column. If a side has only a heading and an image or a video, it shrinks to fit the slide. Code fences keep their normal syntax highlighting and [code attributes](syntax.md#motion-attributes).

```markdown
# Count the cups

::: {use=compare}
## Orders

~~~ruby
cups.size
~~~

## Cups

~~~ruby
cups.sum
~~~
:::
```

## Metric

Put one value in a paragraph or heading. An optional second paragraph explains what the value measures.

```markdown
# Morning rush

::: {use=metric}
84%

of orders were to go
:::
```

## Metrics in a row

List two to four values, each in bold and followed by what it measures. The values share a size at which each fits on one line. This requires Suada 1.42 or later. To put other content next to a value, use a metric with one value in the [`columns` layout](syntax.md#layout-contracts).

```markdown
# Third quarter

::: {use=metric}
- **$4.82M** revenue, up 12%
- **1,240** new customers
- **-2.1%** visits
:::
```

## Timeline

Write one list in chronological order. Use bold text for the date or time in each entry.

```markdown
# First batch

::: {use=timeline}
- **07:00** Heat water
- **07:03** Grind beans
- **07:05** Brew
:::
```

## References

List the resources people can open after the talk. To show a QR code beside the list, enable the [QR plugin](api.md#experimental-plugins) and add a QR fence. A regular image also works. For links alone, omit both the front matter and the QR fence.

```markdown
---
plugins: qr
---
# Read more

::: {use=references}
- [Guide](https://ydah.github.io/suada/)
- [Source](https://github.com/ydah/suada)

~~~qr {alt="Suada guide"}
https://ydah.github.io/suada/
~~~
:::
```

## Hero

Use one heading or paragraph for the main point and an optional paragraph for context.

```markdown
# Takeaway

::: {use=hero}
## Count cups.

One order can fill a tray.
:::
```

## Transform

Separate the input, operation and output with blank lines. To change the direction or line style, put an [arrow](diagrams.md#arrow) in the middle block. It replaces the default right arrow.

Advance to the second step to follow the keyed value from the output to the next input.

```markdown
# Order total

::: {use=transform}
`2 + 3`

Add

[5]{k=cups}
:::

+++ {carry}

::: {use=transform}
[5]{k=cups}

× €3

€15
:::
```

## Pipeline

Write the stages as a list. Use `active` to highlight a unique label, a [motion key](syntax.md#motion-attributes) on an item’s text, or a position starting at 1. Labels match regardless of case. Omit `active` to show the full route without a highlight. Advance to follow the source through the compiler.

```markdown
# Compiler stages

::: {use=pipeline active=lexer}
- Lexer
- Parser
- Emitter
:::

+++ {carry}

::: {use=pipeline active=parser}
- Lexer
- Parser
- Emitter
:::

+++ {carry}

::: {use=pipeline active=emitter}
- Lexer
- Parser
- Emitter
:::
```

## Steps

A numbered outline shows the current task in context. Use the same `active` options as in a pipeline. Advance once to move the highlight.

```markdown
# Make an espresso

::: {use=steps active=1}
1. Grind
2. Tamp
3. Extract
:::

+++ {carry}

::: {use=steps active=2}
1. Grind
2. Tamp
3. Extract
:::
```

## Chain

Show intermediate results in order, with an arrow between each pair. Set `active` by label, key or position. Moving the highlight between steps keeps the other values in place.

```markdown
# Fold constants

::: {use=chain active=2}
1. `2 + 3 × 4`
2. `2 + 12`
3. `14`
:::

+++ {carry}

::: {use=chain active=3}
1. `2 + 3 × 4`
2. `2 + 12`
3. `14`
:::
```

## Exclusions

List the choices you ruled out. Each item in the flat list gets a strike through it. State the restriction in the title so it also makes sense when read aloud.

```markdown
# No extra tools

::: {use=exclusions}
- Scripts
- Plugins
- APIs
:::
```

## Code wall

Place a short takeaway over a code sample. Use this when the audience only needs the conclusion. To explain individual lines, use a [code block](components.md) instead.

```markdown
# Sales by day

::: {use=code-wall}
~~~sql
SELECT day, SUM(total) AS sales
FROM orders WHERE paid = TRUE
AND created_at >= '2026-01-01'
GROUP BY day HAVING SUM(total)>0
ORDER BY day DESC LIMIT 30
~~~

One query.
:::
```

## Layers

List the layers from top to bottom in one flat list. Set `active` by label, motion key or position as in a [pipeline](#pipeline). Advance to follow the lookup from the API to the database.

```markdown
# Order lookup

::: {use=layers active=API}
- Kiosk
- API
- Database
:::

+++ {carry}

::: {use=layers active=Database}
- Kiosk
- API
- Database
:::
```

## Checklist

Start each item in a flat list with `[x]` for a completed task or `[ ]` for a pending one. The checkboxes are read-only during a talk.

```markdown
# Opening shift

::: {use=checklist}
- [x] Heat the water
- [x] Grind the beans
- [ ] Pull a shot
:::
```

## Code result

Write two code blocks. Put the source in the first and the output in the second. Suada displays the output you supply.

```markdown
# Cups sold

::: {use=code-result}
~~~ruby
cups = [2, 1, 3]
puts cups.sum
~~~

~~~
6
~~~
:::
```

## Quote

Write a block quote. To credit the speaker, leave a blank line and add a paragraph underneath.

```markdown
# At the counter

::: {use=quote}
> Same as yesterday?

The morning barista
:::
```

## Bars

Use a table with a header and at least one data row. Give each bar a label and a number, such as `32`, `4.5` or `1,200`. All numbers can share a unit, such as `$32`, `45%`, `120 ms` or `30分`. Full-width digits, as in `１２０`, also work. The largest value fills the available width. If all values are zero, only the labels and numbers appear. Bars for negative numbers, such as `-8`, point to the left from a line at zero (Suada 1.41 or later).

```markdown
# First hour

::: {use=bars}
| Drink | Cups |
| ----- | ---- |
| Latte | 32   |
| Mocha | 24   |
| Tea   | 12   |
:::
```

Set `active` to highlight a bar, counting from 1 after the header, as in `{use=bars active=2}`. The other bars fade. Move the highlight between steps to explain one bar at a time.

The table of this and every other component can also come from [CSV or a spreadsheet](sources.md#make-a-table-from-csv).

## Grouped bars

To compare up to four numbers for each label, add columns to the table of `bars`. Each column gets a color, and the header shows which one.

```markdown
# Two mornings

::: {use=bars}
| Drink | Monday | Friday |
| ----- | ------ | ------ |
| Latte | 24     | 32     |
| Mocha | 26     | 21     |
:::
```

## Stacked bars

To show what adds up to each total, set `variant=stacked`. Each row becomes one bar with a part for each number and the total at its end. Use two to four columns of nonnegative numbers. A number that does not fit into its part of the bar stays hidden. Percentages have no total.

```markdown
# Orders per morning

::: {use=bars variant=stacked}
| Day    | Latte | Mocha | Tea |
| ------ | ----- | ----- | --- |
| Monday | 24    | 26    | 8   |
| Friday | 32    | 21    | 14  |
:::
```

## Line

Show how numbers change over time. Use a table with the labels of the horizontal axis in the first column and one to four lines in the others. Values can be negative, have decimals or group thousands, such as `-2.5` and `1,200`. A unit on all numbers, such as `-$32`, `45%`, `120 ms` or `30分`, also appears on the vertical axis. An empty cell leaves a gap in the line, such as for months to come. The vertical axis starts at zero unless all values are far from it.

```markdown
# Cups per month

::: {use=line}
| Month | 2025 | 2026 |
| ----- | ---- | ---- |
| Jan   | 120  | 180  |
| Feb   | 135  | 210  |
| Mar   | 150  | 260  |
| Apr   | 145  | 340  |
:::
```

Set `active` to highlight a line, counting from 1, as in `{use=line active=2}`. The other lines fade.

Each line has its name at its end. If the names would touch or a line stops early, they move above the chart. If the labels of the horizontal axis do not all fit, the chart shows every second or third one, for example. Below a title, the chart becomes lower if there is little room for it. Screen readers and the reading page get the table.

## Matrix

Compare options in a table with at least two columns and one data row. Set `active` to highlight a row, counting from 1 after the header.

```markdown
# Choose a drink

::: {use=matrix active=2}
| Drink | Milk | Price |
| ----- | ---- | ----- |
| Tea   | No   | €3    |
| Latte | Yes  | €4    |
| Mocha | Yes  | €5    |
:::
```

## Branch

Write a question, leave a blank line, then list at least two outcomes without nesting. As in [Pipeline](#pipeline), `active` selects an outcome by label, motion key or position starting at 1. Advance once to highlight the other answer.

```markdown
# Take the order

::: {use=branch active=1}
For here?

- Yes · Mug
- No · Cup
:::

+++ {carry}

::: {use=branch active=2}
For here?

- Yes · Mug
- No · Cup
:::
```

## Flowchart

Connect boxes with arrows. Write one row for each arrow, with the box that it leaves, the box that it points to and an optional label. Rows with the same text meet in the same box, so arrows can split, join and lead back. An arrow from a box to itself is drawn as a loop (Suada 1.39 or later). Suada places up to 30 boxes for you, from left to right if they fit the slide or the column and from top to bottom otherwise. Set `variant=right` or `variant=down` to choose, for example in a narrow part of your own layout.

Set `active` to the label of a box or to its number in the order of the table. Advance to follow the order.

```markdown
# When an order arrives

::: {use=flowchart active=Pay}
| From    | To      | Label    |
| ------- | ------- | -------- |
| Order   | Pay     |          |
| Pay     | Brew    | accepted |
| Pay     | Order   | declined |
| Brew    | Counter | here     |
| Brew    | Rider   | to go    |
:::

+++ {carry}

::: {use=flowchart active=Brew}
| From    | To      | Label    |
| ------- | ------- | -------- |
| Order   | Pay     |          |
| Pay     | Brew    | accepted |
| Pay     | Order   | declined |
| Brew    | Counter | here     |
| Brew    | Rider   | to go    |
:::
```

## Flowchart frames

To draw a frame around some of the boxes of a flowchart, add a list below the table. Each item is the title of a frame, and the items under it are the labels of its boxes.

```markdown
# Who does what

::: {use=flowchart}
| From  | To    | Label  |
| ----- | ----- | ------ |
| Guest | Till  | orders |
| Till  | Brew  |        |
| Brew  | Serve |        |

- Behind the counter
  - Till
  - Brew
  - Serve
:::
```

## Shortcuts

Use a two-column table with one shortcut per row. Wrap each key in backticks in the first column. For a combination, write `` `Ctrl` + `K` ``. Describe the action in the second column.

```markdown
# Presenter keys

::: {use=shortcuts}
| Keys | Action    |
| ---- | --------- |
| `B`  | Blackout  |
| `Z`  | Zoom      |
| `?`  | Shortcuts |
:::
```

## Anatomy

Split an expression into at least two parts. Pair each part with a short caption in a two-column table. The rows appear from left to right. Set `active` to highlight a part, counting from 1 after the header.

```markdown
# Request line

::: {use=anatomy active=2}
| Part     | Meaning |
| -------- | ------- |
| GET      | Method  |
| /orders  | Path    |
| HTTP/1.1 | Version |
:::
```

## Sequence

Give each message a sender, a recipient and a short description. A participant can also send a message to itself (Suada 1.39 or later). Use plain text for names. Participants appear in the order you first mention them. To draw a dashed arrow, add a fourth column and write `reply` in the row of the message (Suada 1.40 or later). Leave the other cells of that column empty. Set `active` to the message number, starting at 1. Advance to follow the reply.

```markdown
# Place an order

::: {use=sequence active=1}
| From  | To    | Message |
| ----- | ----- | ------- |
| Kiosk | API   | Order   |
| API   | Kiosk | Receipt |
:::

+++ {carry}

::: {use=sequence active=2}
| From  | To    | Message |
| ----- | ----- | ------- |
| Kiosk | API   | Order   |
| API   | Kiosk | Receipt |
:::
```

## Waterfall

List each task with its start time and duration. Write all numbers with the same unit, such as `1.5 ms` or `30分`, or all without one. Start times can be zero or greater. Durations must be positive. Set `active` to the task number, starting at 1. Here, steaming starts five seconds into brewing.

```markdown
# Make a latte

::: {use=waterfall active=2}
| Task  | Start | Duration |
| ----- | ----- | -------- |
| Brew  | 0     | 25       |
| Steam | 5     | 15       |
| Pour  | 25    | 5        |
:::
```

## Breakdown

Show how each item contributes to a total. Use a two-column table of labels and nonnegative numbers, including decimals. At least one value must be positive. Each segment shows its share of the total. The legend keeps the original values. Set `active` to highlight an item, counting from 1 after the header, as in `{use=breakdown active=2}`.

```markdown
# First 100 cups

::: {use=breakdown}
| Drink | Cups |
| ----- | ---- |
| Latte | 50   |
| Mocha | 30   |
| Tea   | 20   |
:::
```

## Agenda

List the sections of the deck. Suada marks the section on screen, and each name links to the first slide of its section. The list follows the deck when you add, move or rename a section. Leave the group empty and set `section` on the first slide of each section.

```markdown
<!-- {"section":"Beans"} -->
# Today at the bar

::: {use=agenda}
:::

---

<!-- {"section":"Water"} -->
# Water

::: {use=agenda}
:::

---

<!-- {"section":"Milk"} -->
# Milk

::: {use=agenda}
:::
```
