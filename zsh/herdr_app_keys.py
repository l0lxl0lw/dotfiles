"""Merge the hubs' herdr-app/keys.json bindings into the Herdr app's keys.json.

usage: herdr_app_keys.py [--dry-run] TARGET STATE HUB_KEYS...

TARGET is the app's keys.json; STATE remembers which bindings this sync wrote,
so a binding a hub drops is removed again and one the person rebinds by hand is
left alone. A later hub wins a key. A key the person already uses for something
else is reported and skipped, never replaced. The last stdout line is
"counts <set> <removed> <skipped>" for the caller's report.
"""
import json
import os
import sys
import tempfile


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def valid_action(value):
    if isinstance(value, str):
        return bool(value)
    return isinstance(value, dict) and isinstance(value.get("command"), str) and isinstance(value.get("args", {}), dict)


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".keys.", suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)


def main(argv):
    dry = argv[:1] == ["--dry-run"]
    if dry:
        argv = argv[1:]
    target, state_path, hub_files = argv[0], argv[1], argv[2:]
    n_set = n_removed = n_skipped = 0

    def done():
        print(f"counts {n_set} {n_removed} {n_skipped}")
        return 0

    if not os.path.isfile(target):
        # The app writes its defaults on first start; a partial file would replace them.
        return done()
    try:
        keys = load(target)
        if not isinstance(keys, dict):
            raise ValueError("not an object")
    except (OSError, ValueError) as e:
        print(f"hubs_sync: {target} is not valid JSON ({e}); hub keys not merged", file=sys.stderr)
        n_skipped += 1
        return done()

    want, source = {}, {}
    for path in hub_files:
        try:
            hub_keys = load(path)
        except (OSError, ValueError) as e:
            print(f"hubs_sync: {path} is not valid JSON ({e}); skipped", file=sys.stderr)
            n_skipped += 1
            continue
        if not isinstance(hub_keys, dict):
            print(f"hubs_sync: {path} must be an object of sections; skipped", file=sys.stderr)
            n_skipped += 1
            continue
        for section, bindings in hub_keys.items():
            if not isinstance(bindings, dict):
                print(f"hubs_sync: {path} section {section!r} is not an object; skipped", file=sys.stderr)
                n_skipped += 1
                continue
            for key, action in bindings.items():
                if not valid_action(action):
                    print(f"hubs_sync: {path} {section}/{key} is not a command string or {{command, args}}; skipped", file=sys.stderr)
                    n_skipped += 1
                    continue
                if (section, key) in source:
                    print(f"override herdr-app key '{section}/{key}': {path} over {source[section, key]}")
                want.setdefault(section, {})[key] = action
                source[section, key] = path

    try:
        state = load(state_path) if os.path.isfile(state_path) else {}
    except (OSError, ValueError):
        state = {}
    owned = lambda s, k: k in state.get(s, {}) and keys.get(s, {}).get(k) == state[s][k]

    new = json.loads(json.dumps(keys))
    new_state = {}
    for section, bindings in state.items():
        for key in bindings:
            if key not in want.get(section, {}) and owned(section, key):
                del new[section][key]
                n_removed += 1
                if dry:
                    print(f"would remove herdr-app key {section}/{key}")
    for section, bindings in want.items():
        for key, action in bindings.items():
            current = keys.get(section, {}).get(key)
            if current != action and current is not None and not owned(section, key):
                print(f"hubs_sync: herdr-app key {section}/{key} is already bound to {json.dumps(current)}; left as it is", file=sys.stderr)
                n_skipped += 1
                continue
            new_state.setdefault(section, {})[key] = action
            if current != action:
                new.setdefault(section, {})[key] = action
                n_set += 1
                if dry:
                    print(f"would bind herdr-app key {section}/{key}")

    if not dry:
        if new != keys:
            write_json(target, new)
        if new_state != state:
            if new_state:
                write_json(state_path, new_state)
            elif os.path.exists(state_path):
                os.remove(state_path)
    return done()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
