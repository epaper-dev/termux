# Rules for agents that work on Rootbridge

## Voice commands

A sentence that controls the reading aloud and still reaches the agent is missing from the list. Add it, do not only answer it.
The same sentence stands in all of these places:

1. `guest/claude/speak.py`: the `*_SENTENCES` of its group, written as it is shown.
2. `termux/lib/rootbridge-lib.sh`: `RB_SPEAK_SENTENCES`, in lower case and without marks.
3. `README.md`, `README.de.md` and `README.es.md`: the list of the voice commands.

- Three words or more: Claude Code does not send a single dictated word by itself.
- Nothing that could be a task for the agent: the whole prompt is compared, and a match never reaches it.
- `tests/test_speak.py` and `tests/test_voice.sh` fail when the places differ.

## Two variants: with and without root

Everything has to work on an ordinary phone without root as well; root only adds protection and convenience. For every change:

- Say what it does without root. What Android allows an app by itself (a permission, a page of its settings) goes that way first.
- Ask `rb_have_root` (`termux/lib/rootbridge-lib.sh`), never `command -v su`: Termux brings a `su` script on every phone.
- Without root a command ends at once and names the way that is left; the installer leaves the question out.
- Add the case without root to `tests/test_noroot.sh`, and the table "With and without root" of the three READMEs when it changes.

## Version number

`VERSION` goes up by itself about a minute after every merge into `main` (`.github/workflows/rootbridge_version.yml`, https://github.com/yurijde/versioning). Do not
change it in a pull request. A collecting branch counts nothing: its changes reach `main` together and are one step.

- Before a merge into `main` with 300 changed lines or more, or with a new function, ask the user: keep counting (`version:patch`), a new function
  (`version:minor`) or a rebuild (`version:major`). Set that label; the check "Version decided" is red without one on a large change.
- Without a label the last part goes up. Wait for the new number before you tell the user to update a phone.
- The apps of the agents have a number of their own (`versionCode`): each build of them needs the word of the user.
