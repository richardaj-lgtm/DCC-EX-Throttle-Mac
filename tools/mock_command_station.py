#!/usr/bin/env python3
"""
Mock EX-CommandStation for trying DCC-EX Throttle without the layout.

Speaks enough of the native DCC-EX protocol (v5.4) on TCP port 2560 to exercise
every screen of the app: roster, turnouts, routes/automations, track power and
current, loco speed/functions and programming-track reads/writes. Replies and
broadcasts use the same formats as the real firmware.

    python3 mock_command_station.py            # listens on 0.0.0.0:2560
    python3 mock_command_station.py --port 2561 --advertise

--advertise registers a _withrottle._tcp service with macOS dns-sd so the app
finds it under "Found on this network".
"""
import argparse, random, re, shlex, socket, subprocess, threading, time

ROSTER = {
    3: ("Class 08 shunter", "Lights/*Horn/Cab light"),
    47: ("Class 47 Brush", "Lights/*Horn hi/*Horn lo/Engine/Cab light"),
    6336: ("GWR 4-6-0", "Lights/*Whistle/Bell/*Coal shovel/Steam"),
}
TURNOUTS = {1: ("Yard throat", False), 2: ("Coal yard exit", True), 17: ("Loop entry", False),
            9001: ("Light: Circuit A - station platform", False), 9002: ("Light: Circuit B - yard floodlights", False)}
ROUTES = {100: ("R", "Yard to main"), 101: ("R", "All turnouts normal"), 200: ("A", "Shuttle in the loop"),
          9101: ("R", "Lights: all on"), 9102: ("R", "Lights: all off")}

lock = threading.Lock()
clients = []
locos = {}          # cab -> [speedbyte, functions]
power = {"A": False, "B": False}
modes = {"A": "MAIN", "B": "PROG"}
joined = False
decoder = {1: 3, 29: 6, 19: 0}


def broadcast(text):
    with lock:
        for c in list(clients):
            try:
                c.sendall(text.encode())
            except OSError:
                clients.remove(c)


def power_broadcast():
    out = "".join(f"<p{1 if power[t] else 0} {t}>\n" for t in sorted(power))
    on = sum(power.values())
    if on == 0:
        out += "<p0>\n"
    elif on == len(power):
        out += "<p1>\n"
    if joined:
        out += "<p1 JOIN>\n"
    else:
        if power["A"]:
            out += "<p1 MAIN>\n"
        if power["B"]:
            out += "<p1 PROG>\n"
    broadcast(out)


def loco_line(cab):
    sb, fn = locos[cab]
    slot = list(locos).index(cab)
    return f"<l {cab} {slot} {sb} {fn}>\n"


def handle(cmd, send):
    global joined
    if not cmd:
        return
    op, rest = cmd[0], cmd[1:].strip()
    try:
        p = shlex.split(rest)
    except ValueError:
        p = rest.split()
    if op == "s":
        send("<iDCC-EX V-5.4.10 / MOCK / NO_SHIELD G-mock>\n")
        for i, (_, th) in TURNOUTS.items():
            send(f"<H {i} {1 if th else 0}>\n")
    elif op in "01" and len(p) <= 1:
        on = op == "1"
        tgt = p[0].upper() if p else ""
        if tgt == "":
            for t in power: power[t] = on
            if not on: joined = False
        elif tgt == "MAIN":
            power["A"] = on
            if not on: joined = False
        elif tgt == "PROG":
            power["B"] = on; joined = False
        elif tgt == "JOIN" and on:
            joined = True; power["A"] = power["B"] = True
        elif tgt in power:
            power[tgt] = on
            if not on: joined = False
        else:
            send("<X>\n"); return
        power_broadcast()
    elif op == "!":
        for cab in locos:
            locos[cab][0] = (locos[cab][0] & 0x80) | 1
            broadcast(loco_line(cab))
    elif op == "t":
        cab = int(p[0])
        if len(p) == 1:
            if cab in locos:
                send(loco_line(cab))
            else:
                send(f"<l {cab} -1 128 0>\n")
            return
        speed, d = int(p[1]), int(p[2])
        code = 1 if speed < 0 else (0 if speed == 0 else speed + 1)
        locos.setdefault(cab, [128, 0])[0] = code | (128 if d else 0)
        broadcast(loco_line(cab))
    elif op == "F":
        cab, fnum, on = int(p[0]), int(p[1]), int(p[2])
        l = locos.setdefault(cab, [128, 0])
        l[1] = (l[1] | (1 << fnum)) if on else (l[1] & ~(1 << fnum))
        broadcast(loco_line(cab))
    elif op == "-":
        cab = int(p[0]) if p else None
        for c in ([cab] if cab else list(locos)):
            if c in locos:
                del locos[c]
                broadcast(f"<l {c} 0 1 0>\n<- {c}>\n")
    elif op == "T" and len(p) == 2:
        i = int(p[0])
        if i not in TURNOUTS:
            send("<X>\n"); return
        th = p[1] in ("1", "T")
        TURNOUTS[i] = (TURNOUTS[i][0], th)
        broadcast(f"<H {i} {1 if th else 0}>\n")
    elif op == "J":
        sub, args = p[0].upper() if p else "", p[1:]
        if sub == "R":
            if args:
                i = int(args[0]); name, fns = ROSTER.get(i, ("", ""))
                send(f'<jR {i} "{name}" "{fns}">\n')
            else:
                send("<jR " + " ".join(map(str, ROSTER)) + ">\n")
        elif sub == "T":
            if args:
                i = int(args[0])
                if i in TURNOUTS:
                    d, th = TURNOUTS[i]; send(f'<jT {i} {"T" if th else "C"} "{d}">\n')
                else:
                    send(f"<jT {i} X>\n")
            else:
                send("<jT " + " ".join(map(str, TURNOUTS)) + ">\n")
        elif sub == "A":
            if args:
                i = int(args[0]); k, d = ROUTES.get(i, ("X", ""))
                send(f'<jA {i} {k} "{d}">\n')
            else:
                send("<jA " + " ".join(map(str, ROUTES)) + ">\n")
        elif sub == "I":
            vals = []
            for t in sorted(power):
                running = sum(1 for sb, _ in locos.values() if (sb & 0x7F) > 1)
                vals.append(str(int(60 + running * 180 + random.randint(0, 25))) if power[t] else "0")
            send("<jI " + " ".join(vals) + ">\n")
        elif sub == "G":
            send("<jG 5000 250>\n")
        else:
            send("<X>\n")
    elif op == "=":
        for t in sorted(modes):
            send(f"<= {t} {modes[t]}>\n")
    elif op == "/":
        m = re.match(r"START\s+(\d+)(?:\s+(\d+))?", rest, re.I)
        if m:
            a, b = m.groups()
            rid = int(b) if b else int(a)
            if rid in (9101, 9102):   # lighting scenes throw/close the light "turnouts"
                for i in (9001, 9002):
                    TURNOUTS[i] = (TURNOUTS[i][0], rid == 9101)
                    broadcast(f"<H {i} {1 if rid == 9101 else 0}>\n")
                return
            broadcast(f"<jB {rid} 1>\n")
            threading.Timer(3, lambda: broadcast(f"<jB {rid} 0>\n")).start()
            broadcast(f'<m "Started {ROUTES.get(rid, ("", "route"))[1]}">\n')
    elif op == "R":
        time.sleep(0.6)
        if not p:
            send(f"<r {decoder[1]}>\n")
        else:
            cv = int(p[0]); send(f"<v {cv} {decoder.get(cv, 0)}>\n")
    elif op == "V":
        time.sleep(0.4)
        cv = int(p[0]); send(f"<v {cv} {decoder.get(cv, 0)}>\n")
    elif op == "W":
        time.sleep(0.8)
        if len(p) == 1:
            decoder[1] = int(p[0]); send(f"<w {p[0]}>\n")
        else:
            decoder[int(p[0])] = int(p[1]); send(f"<r {p[0]} {p[1]}>\n")
    elif op in "wb":
        pass  # POM: no reply, as on the real thing
    elif op == "D":
        # diagnostics/tuning; behave like the FINE ACK firmware when asked
        if len(p) >= 3 and p[0].upper() == "ACK" and p[1].upper() == "FINE":
            n = int(p[2])
            send("<* Ack fine off *>\n" if n == 0 else f"<* Ack fine {n // 10}.{n % 10}mA *>\n")
        elif len(p) >= 2 and p[0].upper() == "ACK" and p[1].upper() in ("ON", "OFF", "1", "0"):
            send(f"<* Ack diag {'on' if p[1].upper() in ('ON', '1') else 'off'} *>\n")
    else:
        send("<X>\n")


def serve(conn, addr):
    print("client", addr)
    with lock:
        clients.append(conn)
    buf = ""
    def send(t):
        try: conn.sendall(t.encode())
        except OSError: pass
    try:
        while True:
            data = conn.recv(1024)
            if not data:
                break
            buf += data.decode(errors="replace")
            while "<" in buf and ">" in buf[buf.index("<"):]:
                s = buf.index("<"); e = buf.index(">", s)
                cmd = buf[s + 1:e]; buf = buf[e + 1:]
                print(addr[0], "->", f"<{cmd}>")
                handle(cmd.strip(), send)
    finally:
        with lock:
            if conn in clients: clients.remove(conn)
        conn.close()
        print("closed", addr)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=2560)
    ap.add_argument("--advertise", action="store_true", help="advertise via macOS dns-sd")
    a = ap.parse_args()
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", a.port)); s.listen()
    if a.advertise:
        subprocess.Popen(["dns-sd", "-R", "Mock DCC-EX", "_withrottle._tcp", "local", str(a.port)])
    print(f"Mock EX-CommandStation listening on port {a.port}")
    while True:
        c, addr = s.accept()
        threading.Thread(target=serve, args=(c, addr), daemon=True).start()


if __name__ == "__main__":
    main()
