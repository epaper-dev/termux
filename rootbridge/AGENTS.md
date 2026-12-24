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
