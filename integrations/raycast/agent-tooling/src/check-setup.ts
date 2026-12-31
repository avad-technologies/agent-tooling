import { Toast, showHUD, showToast } from "@raycast/api";
import {
  checkAgentToolingSetup,
  userMessageForError,
} from "./lib/agent-tooling";

export default async function CheckSetupCommand() {
  try {
    const report = await checkAgentToolingSetup();
    if (report.isHealthy) {
      await showHUD("Agent setup looks good");
      return;
    }

    const count = report.unavailableTargets.length;
    const available = Math.max(0, report.observations.length - count);
    const noun = available === 1 ? "app" : "apps";
    await showToast({
      style: available ? Toast.Style.Success : Toast.Style.Failure,
      title: `${available} coding ${noun} available`,
      message: `Missing commands for ${report.unavailableTargets.join(", ")}`,
    });
  } catch (error: unknown) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Setup check failed",
      message: userMessageForError(error),
    });
  }
}
