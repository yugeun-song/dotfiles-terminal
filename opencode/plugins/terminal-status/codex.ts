import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { readWindows } from "./limits.js";
import type { Windows } from "./limits.js";

const queryTimeout = 12000;

type CodexWindow = { usedPercent?: unknown; resetsAt?: unknown; windowDurationMins?: unknown };
type CodexBucket = { limitId?: string; primary?: CodexWindow; secondary?: CodexWindow };

export async function localCodexLimits(signal: AbortSignal): Promise<Windows> {
    const process = spawn("codex", ["app-server", "--forced-login-method", "chatgpt", "--stdio"], {
        signal: AbortSignal.any([signal, AbortSignal.timeout(queryTimeout)]),
        stdio: ["pipe", "pipe", "ignore"],
    });
    const replies = createInterface({ input: process.stdout });
    const send = (message: object) => process.stdin.write(`${JSON.stringify(message)}\n`);
    try {
        return await new Promise<Windows>((resolve) => {
            process.once("error", () => resolve({}));
            process.stdin.once("error", () => resolve({}));
            replies.once("close", () => resolve({}));
            replies.on("line", (line) => {
                let reply: {
                    id?: number;
                    result?: {
                        rateLimits?: CodexBucket;
                        rateLimitsByLimitId?: Record<string, CodexBucket>;
                    };
                };
                try {
                    reply = JSON.parse(line);
                } catch {
                    return;
                }
                if (reply?.id === 1) {
                    if (!reply.result) return resolve({});
                    send({ method: "initialized", params: {} });
                    send({ id: 2, method: "account/rateLimits/read" });
                }
                if (reply?.id === 2) {
                    const single = reply.result?.rateLimits;
                    const bucket =
                        reply.result?.rateLimitsByLimitId?.codex ??
                        (single?.limitId && single.limitId !== "codex" ? undefined : single);
                    resolve(
                        readWindows(
                            [bucket?.primary, bucket?.secondary].map((window) => ({
                                used_percent: window?.usedPercent,
                                reset_at: window?.resetsAt,
                                window_minutes: window?.windowDurationMins,
                            })),
                        ),
                    );
                }
            });
            send({
                id: 1,
                method: "initialize",
                params: { clientInfo: { name: "terminal-status", version: "1" } },
            });
        });
    } finally {
        process.stdin.end();
        replies.close();
    }
}
