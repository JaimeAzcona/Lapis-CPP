import hashlib
import base64
import json
import unittest

from verify_gate_artifacts import _native_typing, _native_ui


class NativeGateTests(unittest.TestCase):
    def setUp(self):
        self.manifest = dict(commit="c", source_tree="s", tests_tree="t", scripts_tree="b")
        self.identity = dict(candidate="c", source_tree="s", tests_tree="t", scripts_tree="b", exit=0)
        self.files = {}

    def put(self, name, value):
        self.files[name] = value.encode() if isinstance(value, str) else value

    def read(self, name):
        return self.files[name]

    def typing(self):
        exe = b"audit binary"
        sha = hashlib.sha256(exe).hexdigest()
        self.put("gates/typing/devcpp.exe", exe)
        self.put("gates/typing/build.json", json.dumps(dict(self.identity, build="SPIDER_MEMORY_AUDIT", executable_sha256=sha)))
        self.put("gates/typing/run.json", json.dumps(dict(self.identity, executable_sha256=sha, ime="off",
                                                        rounds=5, keys_per_round=120, units=10000, frequency=1000)))
        for log in ("build.log", "run.log"):
            self.put("gates/typing/" + log, "completed")
        for rnd in range(1, 6):
            for mode in ("no-tab", "mid-build", "settled"):
                base = f"gates/typing/native/{rnd}-{mode}/"
                self.put(base + "keys.csv", "Round,Mode,Ms,Qpc,EndQpc\n" +
                         "".join(f"{rnd},{mode},1,{1000+i},{1001+i}\n" for i in range(120)))
                self.put(base + "run.csv", "Round,Mode,Epoch,SwitchStartQpc,SwitchQpc,SaveQpc\n" +
                         f"{rnd},{mode},7,45,50,100\n")
                self.put(base + "trace.csv", "10,build,7,0,0,0\n30,stores,7,0,0,0\n" +
                         "40,settled_paint,7,0,0,0\n60,build_end,7,0,0,0\n70,input_method,0,0,0,0\n")
                if mode == "mid-build":
                    self.put(base + "trace.csv", "10,build,7,0,0,0\n60,build_end,7,0,1,0\n70,input_method,0,0,0,0\n")

    def ui(self):
        exe = b"candidate binary"
        self.put("gates/ui/devcpp.exe", exe)
        self.put("gates/ui/run.json", json.dumps(dict(self.identity, sampler="WM_NULL", frequency=1000,
                                                     executable_sha256=hashlib.sha256(exe).hexdigest())))
        self.put("gates/ui/build.json", json.dumps(dict(self.identity, build="normal",
                                                       executable_sha256=hashlib.sha256(exe).hexdigest())))
        self.put("gates/ui/build.log", "compiled")
        self.put("gates/ui/image.sha256", hashlib.sha256(exe).hexdigest())
        self.put("gates/ui/views.log", "\n".join(
            [f"PASS {marker}, round {rnd}" for rnd in range(1, 4) for marker in
             ("the graph covers the editor", "Source shows the editor", "Spiderweb stays available")] +
            ["PASS typing in the restored editor reaches it", "PASS a double-click in the graph opens the file",
             "PASS opening from the graph reuses the document", "0 failed."]))
        self.put("gates/ui/samples.csv", "qpc,end_qpc,frequency,hwnd,pid,ok\n0,1,1000,3,4,1\n2,3,1000,3,4,1\n")
        views = self.files["gates/ui/views.log"].decode().splitlines()
        self.put("gates/ui/marks.csv", "qpc,ok,what64\n" + "".join(
            "1,1," + base64.b64encode(line[5:].encode()).decode() + "\n"
            for line in views if line.startswith("PASS ")))

    def test_typing_binding_and_phase(self):
        self.typing()
        _native_typing(self.read, self.manifest)
        self.put("gates/typing/native/1-mid-build/trace.csv", "10,build,7,0,0,0\n20,stores,7,0,0,0\n")
        with self.assertRaises(ValueError):
            _native_typing(self.read, self.manifest)

    def test_typing_binary_mismatch(self):
        self.typing()
        self.put("gates/typing/devcpp.exe", b"different")
        with self.assertRaises(ValueError):
            _native_typing(self.read, self.manifest)

    def test_ui_cadence_and_identity(self):
        self.ui()
        _native_ui(self.read, self.manifest)
        self.put("gates/ui/samples.csv", "qpc,end_qpc,frequency,hwnd,pid,ok\n0,1,1000,3,4,1\n30,31,1000,3,4,1\n")
        with self.assertRaises(ValueError):
            _native_ui(self.read, self.manifest)


if __name__ == "__main__":
    unittest.main()
