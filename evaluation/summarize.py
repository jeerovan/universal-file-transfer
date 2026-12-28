"""Turn private bench.py output into one JSON record per finished trial."""
import argparse
import json
from pathlib import Path


def measure(case, peers, expected):
    protocol, _, mb, mode = case.split(":")
    sender, receiver = peers["send"], peers["receive"]
    if sender["digest"] != receiver["digest"]:
        raise ValueError("Inconsistent fixture digests")

    def elapsed(peer, start, end, clock=0):
        return (peer[end][clock] - peer[start][clock]) / 1_000_000

    stats = {
        "fixture_sha256": sender["digest"],
        "prehash_s": round(elapsed(sender, "hash", "ready"), 3),
        "setup_ms": round(1000 * elapsed(receiver, "connect", "start"), 1),
    }
    for name, peer in (("sender", sender), ("receiver", receiver)):
        stats[name + "_bytes"] = peer["bytes"]
        stats[name + "_cpu_s"] = round(elapsed(peer, "start", "end", 1), 3)
        stats[name + "_peak_mib"] = round(peer["peakSample"] / 2**20, 2)

    if "peakDownloads" in sender:
        stats["peak_active"] = sender["peakDownloads"]
    if protocol == "https3" or "sockets" in receiver:
        width = 3 if protocol == "https3" else 1
        if receiver.get("sockets") != width or receiver.get("peakActive") != width:
            raise ValueError("Distinct concurrent HTTPS connections not confirmed")
        stats.update(sockets=receiver["sockets"], peak_active=receiver["peakActive"])

    if mode == "cancel":
        if any(p["outcome"] != "cancelled" for p in peers.values()):
            raise ValueError("Incomplete cancellation")
        stats["cancel_cleanup_ms"] = round(1000 * elapsed(receiver, "cancel", "end"), 1)
        return stats

    if any(p["outcome"] != "completed" or p["bytes"] != int(mb) * 1_000_000
           for p in peers.values()):
        raise ValueError("Length or receipt mismatch")
    data = elapsed(receiver, "start", "verify")
    stats.update(data_s=round(data, 3), mb_per_s=round(int(mb) / data, 3),
                 verify_receipt_s=round(elapsed(receiver, "verify", "saved"), 3),
                 saved_s=round(elapsed(receiver, "start", "saved"), 3))
    if protocol == "rtc":
        stats["ice"] = receiver["selected"]
        stats["max_in_flight_bytes"] = sender["maxInFlight"]
        local, remote, protocol = stats["ice"]
        types = {"host", "prflx"} if expected == "tcp" else {"host"}
        if protocol != expected or local not in types or remote not in types:
            raise ValueError(f"Missing direct {expected.upper()} evidence")
    return stats


def summaries(rows, expected="udp"):
    isolated = False
    trial = None
    for event, *args in rows:
        if event == "offline":
            isolated = True
        elif event == "begin":
            if trial is not None:
                raise ValueError("Previous trial incomplete")
            trial = {"case": args[0], "isolated": isolated}
            peers = {}
        elif event == "metrics":
            peers[args[1]] = args[2]
        elif event in ("error", "stalled"):
            trial["error"] = args[2][1] if event == "error" else event
            trial["phase"] = args[2][0]
        elif event in ("pass", "failed"):
            if not trial or trial["case"] != args[0]:
                raise ValueError("Mismatched terminal event")
            trial["status"] = event
            if event == "pass":
                trial.update(measure(args[0], peers, expected))
            else:
                trial.setdefault("error", args[1])
                trial["completed_roles"] = sorted(
                    role for role, peer in peers.items() if peer["outcome"] == "completed")
            yield trial
            trial = None
    if trial is not None:
        raise ValueError("Trial still running or interrupted")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--expected", choices=("udp", "tcp"), default="udp",
                        help="Required protocol for successful WebRTC trials")
    parser.add_argument("logs", nargs="+")
    options = parser.parse_args()
    for filename in options.logs:
        with Path(filename).open(encoding="utf-8-sig") as stream:
            for result in summaries(map(json.loads, stream), options.expected):
                print(json.dumps({"trial": Path(filename).stem, **result}))
