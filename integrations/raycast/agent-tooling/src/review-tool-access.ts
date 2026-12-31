import { Toast, showToast } from "@raycast/api";
import {
  openAgentToolingRoute,
  userMessageForError,
} from "./lib/agent-tooling";

export default async function ReviewToolAccessCommand() {
  const toast = await showToast({
    style: Toast.Style.Animated,
    title: "Opening tool access",
  });
  try {
    await openAgentToolingRoute({ kind: "access" });
    toast.style = Toast.Style.Success;
    toast.title = "Tool access opened";
  } catch (error: unknown) {
    toast.style = Toast.Style.Failure;
    toast.title = "Could not open tool access";
    toast.message = userMessageForError(error);
  }
}
