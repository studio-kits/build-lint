"""Packs src/ into dist/BuildLint.rbxmx, a Studio plugin file. Standard library only.

    python scripts/build_plugin.py
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULES = ("ZFight", "PartLock", "Audit")


def _cdata(text):
    # "]]>" would end the CDATA block early, so it is split across two blocks.
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def _item(class_name, name, source, ref, children=""):
    return (
        f'<Item class="{class_name}" referent="RBX{ref}"><Properties>'
        f'<string name="Name">{name}</string>'
        f'<ProtectedString name="Source">{_cdata(source)}</ProtectedString>'
        f"</Properties>{children}</Item>"
    )


def build(src=ROOT / "src"):
    def read(name):
        return (Path(src) / name).read_text(encoding="utf-8")

    children = "".join(
        _item("ModuleScript", name, read(f"{name}.luau"), i + 1) for i, name in enumerate(MODULES)
    )
    return '<roblox version="4">' + _item("Script", "BuildLint", read("Plugin.server.luau"), 0, children) + "</roblox>\n"


def main():
    out = ROOT / "dist" / "BuildLint.rbxmx"
    out.parent.mkdir(exist_ok=True)
    # No byte-order mark: Studio does not load a plugin file that starts with one.
    out.write_text(build(), encoding="utf-8", newline="\n")
    print(f"Built {out}")


if __name__ == "__main__":
    main()
