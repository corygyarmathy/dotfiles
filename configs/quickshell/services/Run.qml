pragma Singleton

import Quickshell
import Quickshell.Hyprland

// Starts applications through Hyprland, as a keybind would. Started from here
// they would belong to this shell's unit, and close when it restarts.
Singleton {
  function quote(argument: string): string {
    return `'${argument.replace(/'/g, "'\\''")}'`;
  }

  function start(command: var, directory: string): void {
    const line = [...command].map(quote).join(" ");
    const shell = directory === "" ? line : `cd ${quote(directory)} && ${line}`;
    Hyprland.dispatch(`hl.dsp.exec_cmd(${JSON.stringify(shell)})`);
  }
}
