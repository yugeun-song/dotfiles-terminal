import { Plugin } from "@opencode/plugin";
import { limitsRpc, readWindows } from "./limits.js";
import type { CodexWindow, Windows } from "./limits.js";

const cachedSessions = 100;

function headerNumber(headers: Headers, key: string) {
    const value = headers.get(key)?.trim();
    return value ? Number(value) : undefined;
}

function isCodexURL(value: string, protocol: "https:" | "wss:") {
    const url = URL.parse(value);
    return (
        url?.protocol === protocol &&
        ((url.host === "chatgpt.com" && url.pathname === "/backend-api/codex/responses") ||
            (url.host === "api.openai.com" && url.pathname === "/v1/responses"))
    );
}

export default Plugin.define({
    id: "terminal-status",
    async setup(context) {
        const sessions = new Map<string, { limits: Windows; websocket: boolean }>();
        const save = (sessionID: string, limits: Windows, websocket: boolean) => {
            sessions.delete(sessionID);
            sessions.set(sessionID, { limits, websocket });
            if (sessions.size > cachedSessions) sessions.delete(sessions.keys().next().value!);
        };
        await context.rpc.register(limitsRpc, {
            async limits(input) {
                return sessions.get(input.sessionID)?.limits ?? {};
            },
        });
        const openAI = { providerID: "openai" };
        await context.session.hook(
            "http.response",
            (event) => {
                if (event.kind !== "primary") return;
                if (
                    !isCodexURL(event.request.url, "https:") ||
                    (event.response.url && !isCodexURL(event.response.url, "https:"))
                ) {
                    sessions.delete(event.sessionID);
                    return;
                }
                const headers = event.response.headers;
                const windows = ["primary", "secondary"].map((name) => {
                    const prefix = `x-codex-${name}`;
                    return {
                        used_percent: headerNumber(headers, `${prefix}-used-percent`),
                        window_minutes: headerNumber(headers, `${prefix}-window-minutes`),
                        reset_at: headerNumber(headers, `${prefix}-reset-at`),
                    };
                });
                save(event.sessionID, readWindows(windows), false);
            },
            openAI,
        );
        await context.session.hook(
            "experimental.ws.handshake",
            (event) => {
                if (event.kind !== "primary") return;
                if (!isCodexURL(event.url, "wss:")) {
                    sessions.delete(event.sessionID);
                    return;
                }
                save(event.sessionID, sessions.get(event.sessionID)?.limits ?? {}, true);
            },
            openAI,
        );
        await context.session.hook(
            "experimental.ws.receive",
            (event) => {
                if (
                    event.kind !== "primary" ||
                    !sessions.get(event.sessionID)?.websocket ||
                    !event.frame.includes("codex.rate_limits")
                ) {
                    return;
                }
                let frame: {
                    type?: string;
                    metered_limit_name?: string;
                    limit_name?: string;
                    rate_limits?: { primary?: CodexWindow; secondary?: CodexWindow } | null;
                } | null;
                try {
                    frame = JSON.parse(event.frame);
                } catch {
                    return;
                }
                if (frame?.type !== "codex.rate_limits") return;
                const bucket = frame.metered_limit_name ?? frame.limit_name ?? "codex";
                if (typeof bucket !== "string" || bucket.trim().toLowerCase() !== "codex") return;
                const windows = frame.rate_limits;
                save(event.sessionID, readWindows([windows?.primary, windows?.secondary]), true);
            },
            openAI,
        );
        const subscription = new AbortController();
        void (async () => {
            for await (const event of context.event.subscribe({
                signal: subscription.signal,
                types: ["credential.switched"],
            })) {
                if (event.type === "credential.switched" && event.data.integrationID === "openai") {
                    sessions.clear();
                }
            }
        })().catch(() => {});
        return () => subscription.abort();
    },
});
