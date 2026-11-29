"""Launch the operator interface or run its offline checks."""

import argparse
import json
from pathlib import Path

from ddslab.config import Configuration


def main():
    parser = argparse.ArgumentParser(description="DDS 波形实验室")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent,
        help="包含 paths.json 的目录",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="离线编译自检并退出")
    mode.add_argument(
        "--gui-smoke", action="store_true", help="打开测试窗口，完成布局后关闭"
    )
    args = parser.parse_args()
    config = Configuration(args.root)
    if args.check:
        from ddslab.selfcheck import selfcheck

        print(json.dumps(selfcheck(config), indent=2, ensure_ascii=False))
        return
    import tkinter as tk
    from ddslab.gui import LabWindow
    from ddslab.session import Session

    root = tk.Tk()
    app = LabWindow(root, Session(config))
    if args.gui_smoke:
        root.update_idletasks()
        assert root.winfo_ismapped() and app.buttons["preview"].winfo_ismapped()
        assert app.session.fpga is None and app.session.scope is None
        app.alive = False
        root.after_cancel(app.after_id)
        root.destroy()
        print("GUI_OFFLINE_OPEN_PASS")
    else:
        root.mainloop()


if __name__ == "__main__":
    main()
