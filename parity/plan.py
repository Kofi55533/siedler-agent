"""request.env -> job matrix: one entry per runner; every war runner plays four batches side by side."""
import json, os

env = os.environ
kinds, seed = env["KINDS"].split(), int(env["SEED0"])
jobs = []
for kind in ("clean", "fast"):
    if kind in kinds:
        games = int(env[f"{kind.upper()}_GAMES"])
        for i in range(int(env[f"{kind.upper()}_RUNNERS"])):
            jobs.append(dict(name=f"{kind}-{i:02}", kind=kind, seed=seed + 4 * games * i, games=games))
if "tests" in kinds:
    for test in env.get("TESTS", "s5fast s5clean s5rl python ignored").split():
        kind, _, ref = test.partition("@")
        jobs.append(dict(name=f"test-{kind}" + (f"-{ref[:9]}" if ref else ""), kind=kind, seed=0, games=0, ref=ref))
print("matrix=" + json.dumps({"include": jobs}))
