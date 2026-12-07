# maxi

A planner for students who also work, do clinicals or volunteer. It brings classes, study time, shifts, clinicals and life into one calendar.

The current build is the iPad version: a single-file web app (`index.html`) that runs as a Claude artifact.

## Features

- **Planner:** day, week and month spreads you can write on with Apple Pencil (pen, highlighter, eraser, undo/redo). Weeks can start on Sunday or Monday.
- **Snap shifts:** take a screenshot of a work schedule and turn the shifts into events.
- **Canvas import:** import a Canvas calendar from an `.ics` file or a pasted feed link. Each course can get its own label and color.
- **Labels:** color-coded categories with optional hourly rates and tracked hours.
- **Study:** add what you're studying for and how many hours it needs, and maxi spreads that time into free gaps before the due date. Upcoming exams and big assignments are suggested, with their course name. Includes a Pomodoro timer.
- **Money:** hours per week and income per month by label, with an optional monthly income goal and a tax set-aside.
- Light and dark mode.

## Running it

`index.html` is self-contained apart from Google Fonts (Figtree and Caveat). It's built for the Claude artifact runtime: syncing data and the screenshot import use the artifact's `db` and `sample` capabilities. Opened as a plain web page, it still works and saves to the browser's local storage, but screenshot import won't be available.

See [ROADMAP.md](ROADMAP.md) for what's planned next.
