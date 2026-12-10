#!/usr/bin/env python3
"""Launch Xschem and KLayout from a saved project profile."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tkinter as tk
from tkinter import filedialog, messagebox, ttk
from xml.etree import ElementTree


REPO = Path(__file__).resolve().parents[1]
HOOK = "# >>> xschem-tools >>>"
STANDARD_CELLS = {
    "sky130A": "sky130_fd_sc_hd",
    "sky130B": "sky130_fd_sc_hd",
    "gf180mcuC": "gf180mcu_fd_sc_mcu7t5v0",
    "gf180mcuD": "gf180mcu_fd_sc_mcu7t5v0",
    "ihp-sg13g2": "sg13g2_stdcell",
    "ihp-sg13cmos5l": "sg13cmos5l_stdcell",
    "ics55": "ICsprout55_SC9T_BASIC_SVT",
    "asap7": "asap7sc7p5t",
}
DEFAULTS = {
    "name": "",
    "project": "",
    "pdk": "",
    "schematic": "",
    "layout": "",
    "output": "simulations",
    "pdk_root": os.environ.get("PDK_ROOT") or "/foss/pdks",
    "xschem": "xschem",
    "klayout": "klayout",
    "xschem_tools": os.environ.get("XSCHEM_TOOLS") or str(REPO),
    "klayout_tools": os.environ.get("KLAYOUT_TOOLS", ""),
    "klayout_home": os.environ.get("KLAYOUT_HOME", ""),
    "xschem_port": os.environ.get("KT_XSCHEM_PORT", "2021"),
    "layout_port": os.environ.get("KT_LAYOUT_PORT", "2023"),
}
INSTALLATION_FIELDS = {"pdk_root", "xschem", "klayout", "xschem_tools", "klayout_tools", "klayout_home"}


def default_profiles():
    if REPO.is_relative_to("/foss/designs"):
        return Path("/foss/designs/.xschem-tools/projects.json")
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    return config / "xschem-tools" / "projects.json"


def load_profiles(path):
    try:
        with path.open(encoding="utf-8") as file:
            profiles = json.load(file)
    except FileNotFoundError:
        return {}
    if not isinstance(profiles, dict) or any(
        not isinstance(fields, dict) or any(not isinstance(value, str) for value in fields.values())
        for fields in profiles.values()
    ):
        raise ValueError(f"Invalid project profiles in {path}")
    return profiles


def save_profiles(path, profiles):
    path.parent.mkdir(parents=True, exist_ok=True)
    file = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False)
    temporary = Path(file.name)
    try:
        with file:
            json.dump(profiles, file, indent=2)
            file.write("\n")
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def project_folder(values):
    if not values["project"]:
        raise ValueError("Choose a project folder.")
    project = Path(values["project"]).expanduser().resolve()
    if not project.is_dir():
        raise ValueError(f"Project folder does not exist:\n{project}")
    return project


def project_path(project, value):
    # Keep the path's spelling so that symlinked project files open by their chosen name.
    return Path(os.path.abspath(project / Path(value).expanduser()))


def relative_path(project, path):
    if path.is_relative_to(project):
        return str(path.relative_to(project))
    return str(path)


def installed_pdks(root):
    return sorted(entry.name for entry in root.iterdir()
                  if (entry / "libs.tech/xschem/xschemrc").is_file())


def pdk_path(values, project):
    if not values["pdk_root"]:
        raise ValueError("Choose a PDK root in Installation.")
    root = project_path(project, values["pdk_root"])
    pdk = values["pdk"]
    if not pdk or pdk in {".", ".."} or Path(pdk).name != pdk:
        raise ValueError("Choose an installed PDK.")
    path = root / pdk
    if not (path / "libs.tech/xschem/xschemrc").is_file():
        raise ValueError(f"Xschem configuration for {pdk} is missing under:\n{root}")
    return path


def xschem_tools_path(values, project):
    checkout = project_path(project, values["xschem_tools"] or str(REPO))
    if not (checkout / "xschemrc.snippet").is_file():
        raise ValueError(f"Xschem Tools folder must contain xschemrc.snippet:\n{checkout}")
    return checkout


def find_installation(root):
    found = {}
    for field, folder, marker in (
        ("xschem_tools", "xschem-tools", "xschemrc.snippet"),
        ("klayout_tools", "klayout-tools", "python/klayout_tools/sim/__main__.py"),
    ):
        checkout = root / folder
        if (checkout / marker).is_file():
            found[field] = checkout
    for tool in ("xschem", "klayout"):
        for candidate in (root / "bin" / tool, root / tool / "bin" / tool, root / tool / tool):
            if shutil.which(candidate):
                found[tool] = candidate
                break
    for candidate in (root / "pdks", root / "pdk"):
        if candidate.is_dir() and installed_pdks(candidate):
            found["pdk_root"] = candidate
            break
    if (root / ".klayout").is_dir():
        found["klayout_home"] = root / ".klayout"
    return found


def launch_environment(values, project, pdk_dir):
    env = os.environ.copy()
    for field, variable in (("xschem_port", "KT_XSCHEM_PORT"), ("layout_port", "KT_LAYOUT_PORT")):
        port = values[field]
        if not port.isascii() or not port.isdecimal() or len(port) > 5 or not 1 <= int(port) <= 65535:
            raise ValueError(f"{variable} must be a port number from 1 to 65535.")
        env[variable] = str(int(port))
    if env["KT_XSCHEM_PORT"] == env["KT_LAYOUT_PORT"]:
        raise ValueError("Xschem and KLayout need different cross-probe ports.")

    old_pdk = env.get("PDKPATH")
    if not old_pdk and env.get("PDK"):
        old_pdk = str(Path(env.get("PDK_ROOT") or "/foss/pdks") / env["PDK"])
    old_tech = (Path(old_pdk) / "libs.tech/klayout").resolve() if old_pdk else None
    previous_home = Path(env.get("KLAYOUT_HOME") or Path.home() / ".klayout").expanduser().resolve()
    layout_home = project_path(project, values["klayout_home"]) if values["klayout_home"] else previous_home
    if layout_home.exists() and not layout_home.is_dir():
        raise ValueError(f"KLayout data folder must be a directory:\n{layout_home}")
    klayout_paths = [layout_home]
    pdk_klayout = pdk_dir / "libs.tech/klayout"
    klayout_paths.extend(path for path in (pdk_klayout, pdk_klayout / "tech") if path.is_dir())
    for entry in filter(None, env.get("KLAYOUT_PATH", "").split(os.pathsep)):
        path = project_path(project, entry)
        resolved = path.resolve()
        if resolved != previous_home and (old_tech is None or not resolved.is_relative_to(old_tech)):
            klayout_paths.append(path)

    xt = xschem_tools_path(values, project)
    kt_marker = "python/klayout_tools/sim/__main__.py"
    if values["klayout_tools"]:
        kt = project_path(project, values["klayout_tools"])
        if not (kt / kt_marker).is_file():
            raise ValueError(f"KLayout Tools folder must contain {kt_marker}:\n{kt}")
    else:
        candidates = [path / "salt/klayout-tools" for path in klayout_paths]
        candidates.append(xt.resolve().with_name("klayout-tools"))
        kt = next((candidate for candidate in candidates if (candidate / kt_marker).is_file()), None)
    if kt is not None:
        env["KLAYOUT_TOOLS"] = str(kt)
    else:
        env.pop("KLAYOUT_TOOLS", None)

    pdk = pdk_dir.name
    if env.get("PDK") != pdk:
        env.pop("STD_CELL_LIBRARY", None)
    if pdk in STANDARD_CELLS:
        env.setdefault("STD_CELL_LIBRARY", STANDARD_CELLS[pdk])
    env.pop("GF_PDK_OPTION", None)
    if pdk in {"gf180mcuC", "gf180mcuD"}:
        env["GF_PDK_OPTION"] = pdk[-1]
    env.update(
        PDK=pdk,
        PDK_ROOT=str(pdk_dir.parent),
        PDKPATH=str(pdk_dir),
        SPICE_USERINIT_DIR=str(pdk_dir / "libs.tech/ngspice"),
        KLAYOUT_HOME=str(layout_home),
        KLAYOUT_PATH=os.pathsep.join(map(str, dict.fromkeys(klayout_paths))),
        XSCHEM_TOOLS=str(xt),
    )
    if pdk == "ics55":
        env.pop("SPICE_USERINIT_DIR")
    return env


def executable(project, value, tool):
    if not value:
        raise ValueError(f"Choose the {tool} executable in Installation.")
    search = value
    if "/" in value:
        search = str(project_path(project, value))
    path = shutil.which(search)
    if not path:
        raise ValueError(f"{tool} executable was not found or is not executable:\n{value}")
    return os.path.abspath(path)


def input_file(project, value, label, suffixes):
    if not value:
        raise ValueError(f"Choose a {label.lower()}.")
    path = project_path(project, value)
    if path.suffix.lower() not in suffixes or not path.is_file():
        raise ValueError(f"{label} must be an existing {' or '.join(suffixes)} file:\n{path}")
    return str(path)


def klayout_technology(pdk_dir):
    directory = pdk_dir / "libs.tech/klayout/tech"
    technology = directory / f"{pdk_dir.name}.lyt"
    if not technology.is_file():
        candidates = [path for path in directory.glob("*.lyt") if path.is_file()]
        if len(candidates) != 1:
            return None
        technology = candidates[0]
    try:
        return ElementTree.parse(technology).getroot().findtext("name")
    except ElementTree.ParseError as error:
        raise ValueError(f"Invalid KLayout technology file:\n{technology}\n{error}") from error


def klayout_macro_paths(env):
    if "KLAYOUT_TOOLS" not in env:
        return []
    checkout = Path(env["KLAYOUT_TOOLS"])
    roots = [Path(entry) for entry in env["KLAYOUT_PATH"].split(os.pathsep)]
    installed = [root / "salt/klayout-tools" for root in roots
                 if (root / "salt/klayout-tools/pymacros/klayout_tools.lym").is_file()]
    conflict = next((package for package in installed if package.resolve() != checkout.resolve()), None)
    if conflict is not None:
        raise ValueError(
            f"KLayout already loads a different klayout-tools package:\n{conflict}\n\n"
            "Choose that package in Installation or choose a separate KLayout data folder."
        )
    if installed or not (checkout / "pymacros/klayout_tools.lym").is_file():
        return []
    paths = [checkout]
    magic = checkout.resolve().with_name("klayout-magic-pcells")
    if (magic / "pymacros/klayout_magic_pcells.lym").is_file() and not any(
        (root / "salt/klayout-magic-pcells/pymacros/klayout_magic_pcells.lym").is_file() for root in roots
    ):
        paths.insert(0, magic)
    return paths


def launch_commands(values, project, pdk_dir, tools, env):
    commands = {}
    output = None
    if "Xschem" in tools:
        schematic = input_file(project, values["schematic"], "Schematic", (".sch",))
        command = [executable(project, values["xschem"], "Xschem")]
        if values["output"]:
            output = project_path(project, values["output"])
            command.extend(("-o", str(output)))
        commands["Xschem"] = command + [schematic]
    if "KLayout" in tools:
        command = [executable(project, values["klayout"], "KLayout"), "-e"]
        for path in klayout_macro_paths(env):
            command.extend(("-j", str(path)))
        if values["layout"]:
            technology = klayout_technology(pdk_dir)
            if technology:
                command.extend(("-n", technology))
            command.append(input_file(
                project, values["layout"], "Layout", (".gds", ".oas", ".gds2", ".oasis"),
            ))
        commands["KLayout"] = command
    return commands, output


def is_hooked(rc):
    return rc.is_file() and HOOK in rc.read_text(encoding="utf-8", errors="replace").splitlines()


def setup_hook(project, pdk_dir):
    rc = project / "xschemrc"
    system_rc = Path(os.environ.get("XSCHEM_SHAREDIR") or "/foss/tools/xschem/share/xschem") / "xschemrc"
    if rc.is_symlink() or rc.is_relative_to(pdk_dir.parent.resolve()) or rc == system_rc.resolve():
        raise ValueError("Choose a writable project xschemrc outside the PDK and Xschem installation.")
    result = subprocess.run(
        [str(REPO / "scripts/hook-xschemrc.sh"), "--create", str(rc)],
        capture_output=True, text=True,
    )
    if result.returncode:
        raise ValueError(result.stderr.strip() or result.stdout.strip() or "Could not set up Xschem integration.")
    return result.stdout.splitlines()[0]


class Launcher:
    def __init__(self, window, profile_file):
        self.window = window
        self.profile_file = profile_file
        self.profiles = load_profiles(profile_file)
        self.fields = {key: tk.StringVar(value=value) for key, value in DEFAULTS.items()}
        self.selected = tk.StringVar()
        self.status = tk.StringVar()
        self.processes = []
        window.title("Xschem / KLayout Project Launcher")
        window.minsize(650, 420)
        window.columnconfigure(0, weight=1)
        window.rowconfigure(0, weight=1)
        panel = ttk.Frame(window, padding=18)
        panel.grid(sticky="nsew")
        panel.columnconfigure(0, weight=1)

        profiles = ttk.Frame(panel)
        profiles.grid(row=0, column=0, sticky="ew", pady=(0, 12))
        profiles.columnconfigure(1, weight=1)
        ttk.Label(profiles, text="Saved project").grid(row=0, column=0, padx=(0, 12))
        self.profile_picker = ttk.Combobox(
            profiles, textvariable=self.selected, values=sorted(self.profiles), state="readonly",
        )
        self.profile_picker.grid(row=0, column=1, sticky="ew")
        self.profile_picker.bind("<<ComboboxSelected>>", self.select_profile)
        ttk.Button(profiles, text="New Project", command=self.new_project).grid(row=0, column=2, padx=(8, 0))

        tabs = ttk.Notebook(panel)
        tabs.grid(row=1, column=0, sticky="ew")
        project = ttk.Frame(tabs, padding=12)
        installation = ttk.Frame(tabs, padding=12)
        ports = ttk.Frame(tabs, padding=12)
        tabs.add(project, text="Project")
        tabs.add(installation, text="Installation")
        tabs.add(ports, text="Cross-probing")
        for tab in (project, installation, ports):
            tab.columnconfigure(1, weight=1)

        self.add_field(project, 0, "Project name", "name")
        self.add_field(project, 1, "Project folder", "project", "directory")
        ttk.Label(project, text="PDK").grid(row=2, column=0, sticky="w", padx=(0, 12))
        self.pdk_picker = ttk.Combobox(
            project, textvariable=self.fields["pdk"], state="readonly", postcommand=self.refresh_pdks,
        )
        self.pdk_picker.grid(row=2, column=1, sticky="ew", pady=4)
        self.add_field(project, 3, "Schematic", "schematic", (("Xschem schematics", "*.sch"),))
        self.add_field(project, 4, "Layout (optional)", "layout", (("Layouts", "*.gds *.oas *.gds2 *.oasis"),))
        self.add_field(project, 5, "Simulation output", "output", "output")

        ttk.Button(installation, text="Find Tools in Folder…", command=self.find_tools).grid(
            row=0, column=0, columnspan=3, sticky="w", pady=(0, 8),
        )
        self.add_field(installation, 1, "Xschem Tools folder", "xschem_tools", "directory")
        self.add_field(installation, 2, "KLayout Tools folder", "klayout_tools", "directory")
        self.add_field(installation, 3, "KLayout data folder", "klayout_home", "output")
        self.add_field(installation, 4, "PDK root", "pdk_root", "directory")
        self.add_field(installation, 5, "Xschem executable", "xschem", (("All files", "*"),))
        self.add_field(installation, 6, "KLayout executable", "klayout", (("All files", "*"),))
        self.add_field(ports, 0, "Xschem port", "xschem_port")
        self.add_field(ports, 1, "KLayout port", "layout_port")

        setup = ttk.Frame(panel)
        setup.grid(row=2, column=0, sticky="ew", pady=(12, 0))
        ttk.Button(setup, text="Save Project", command=self.save_project).pack(side="left")
        ttk.Button(setup, text="Set Up Xschem Integration", command=self.setup).pack(side="left", padx=8)

        launch = ttk.Frame(panel)
        launch.grid(row=3, column=0, sticky="ew", pady=(10, 6))
        for label, tools in (("Open Xschem", ("Xschem",)), ("Open KLayout", ("KLayout",)),
                             ("Open Both", ("Xschem", "KLayout"))):
            ttk.Button(launch, text=label, command=lambda tools=tools: self.launch(tools)).pack(side="left", padx=(0, 8))
        status = ttk.Label(panel, textvariable=self.status, wraplength=590)
        status.grid(row=4, column=0, sticky="w", pady=(4, 0))
        if self.profiles:
            self.selected.set(next(reversed(self.profiles)))
            self.select_profile()
        else:
            self.new_project()
        window.after(500, self.check_processes)

    def add_field(self, parent, row, label, key, browse=None):
        ttk.Label(parent, text=label).grid(row=row, column=0, sticky="w", padx=(0, 12))
        ttk.Entry(parent, textvariable=self.fields[key], width=42).grid(row=row, column=1, sticky="ew", pady=4)
        if browse:
            ttk.Button(parent, text="Browse…", command=lambda: self.browse(key, browse)).grid(
                row=row, column=2, padx=(8, 0),
            )

    def values(self):
        return {key: value.get().strip() for key, value in self.fields.items()}

    def refresh_pdks(self):
        values = self.values()
        root = project_path(Path(values["project"] or Path.cwd()).expanduser(), values["pdk_root"])
        try:
            choices = installed_pdks(root) if values["pdk_root"] else []
        except OSError:
            choices = []
        self.pdk_picker.configure(values=choices)
        if not choices:
            self.status.set("No PDKs found. Check the PDK root in Installation.")

    def find_tools(self):
        choice = filedialog.askdirectory(parent=self.window, initialdir=REPO.parent)
        if not choice:
            return
        try:
            found = find_installation(Path(choice))
            if not found:
                raise ValueError(f"No known tool paths were found under:\n{choice}")
            for name, path in found.items():
                self.fields[name].set(str(path))
            self.status.set(f"Filled {len(found)} installation paths from {choice}.")
            self.refresh_pdks()
        except (OSError, ValueError) as error:
            self.show_error(error)

    def browse(self, key, mode):
        values = self.values()
        base = Path(values["project"] or Path.cwd()).expanduser().absolute()
        current = project_path(base, values[key])
        start = current if current.is_dir() else current.parent
        initial = start if start.is_dir() else base if base.is_dir() else Path.home()
        options = {"parent": self.window, "initialdir": initial}
        if mode in ("directory", "output"):
            choice = filedialog.askdirectory(**options, mustexist=mode == "directory")
        else:
            choice = filedialog.askopenfilename(**options, filetypes=mode)
        if choice:
            path = Path(choice)
            if values["project"] and key in {"schematic", "layout", "output"}:
                path = relative_path(base, path)
            self.fields[key].set(str(path))
            if key == "project" and not values["name"]:
                self.fields["name"].set(Path(path).name)
            if key in {"project", "pdk_root"}:
                self.refresh_pdks()

    def select_profile(self, _event=None):
        name = self.selected.get()
        profile = self.profiles[name]
        for key, field in self.fields.items():
            field.set(name if key == "name" else profile.get(key, DEFAULTS[key]))
        self.status.set(f"Loaded {name}.")
        self.refresh_pdks()

    def new_project(self):
        self.selected.set("")
        for key, field in self.fields.items():
            if key not in INSTALLATION_FIELDS:
                field.set(DEFAULTS[key])
        self.status.set("Choose a project folder, PDK, and schematic to get started.")
        self.refresh_pdks()

    def save_project(self):
        values = self.values()
        try:
            name = values.pop("name")
            if not name:
                raise ValueError("Enter a project name.")
            project = project_folder(values)
            pdk_path(values, project)
            values["project"] = str(project)
            for key in ("schematic", "layout", "output"):
                if values[key]:
                    values[key] = relative_path(project, project_path(project, values[key]))
            if name in self.profiles and name != self.selected.get():
                if not messagebox.askyesno("Replace saved project?", f"Replace the saved settings for {name}?",
                                           parent=self.window):
                    return
            profiles = self.profiles.copy()
            profiles.pop(name, None)
            profiles[name] = values
            save_profiles(self.profile_file, profiles)
            self.profiles = profiles
            self.profile_picker.configure(values=sorted(profiles))
            self.selected.set(name)
            self.select_profile()
            self.status.set(f"Saved {name}.")
        except (OSError, ValueError) as error:
            self.show_error(error)

    def setup(self):
        try:
            values = self.values()
            project = project_folder(values)
            pdk_dir = pdk_path(values, project)
            checkout = xschem_tools_path(values, project)
            rc = project / "xschemrc"
            if is_hooked(rc):
                self.status.set(f"The existing hook will use {checkout} when opened from this launcher.")
                return
            change = ("Append the integration hook after making a backup." if rc.exists()
                      else "Create a project xschemrc that loads the selected PDK and the integration hook.")
            if messagebox.askokcancel("Set Up Xschem Integration", f"{change}\n\n{rc}", parent=self.window):
                self.status.set(setup_hook(project, pdk_dir))
        except (OSError, ValueError) as error:
            self.show_error(error)

    def launch(self, tools):
        started = []
        try:
            values = self.values()
            project = project_folder(values)
            pdk_dir = pdk_path(values, project)
            env = launch_environment(values, project, pdk_dir)
            commands, output = launch_commands(values, project, pdk_dir, tools, env)
            if output is not None:
                output.mkdir(parents=True, exist_ok=True)
            note = ""
            if "Xschem" in tools and not is_hooked(project / "xschemrc"):
                note = " Use Set Up Xschem Integration to enable the add-on in the project rc."
            for tool, command in commands.items():
                process = subprocess.Popen(command, cwd=project, env=env, start_new_session=True)
                self.processes.append((tool, process))
                started.append(tool)
            self.status.set(f"Started {' and '.join(started)} with {env['PDK']}.{note}")
        except (OSError, ValueError) as error:
            if started:
                self.status.set(f"Started {' and '.join(started)}. The other tool could not be started.")
            self.show_error(error)

    def check_processes(self):
        active = []
        for tool, process in self.processes:
            code = process.poll()
            if code is None:
                active.append((tool, process))
            elif code != 0:
                self.status.set(f"{tool} exited with status {code}. Check the terminal for its output.")
        self.processes = active
        self.window.after(500, self.check_processes)

    def show_error(self, error):
        messagebox.showerror("Project Launcher", str(error), parent=self.window)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profiles", type=Path, default=default_profiles(), help="path to the project profiles JSON")
    args = parser.parse_args()
    try:
        window = tk.Tk()
    except tk.TclError as error:
        print(f"Project Launcher needs a graphical display. {error}", file=sys.stderr)
        return 1
    try:
        Launcher(window, args.profiles.expanduser())
    except (OSError, ValueError) as error:
        messagebox.showerror("Project Launcher", str(error), parent=window)
        window.destroy()
        return 1
    window.mainloop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
