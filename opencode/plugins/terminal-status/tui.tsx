/** @jsxImportSource @opentui/solid */
// Adds what the Claude Code status line shows to OpenCode's own footer and sidebar:
// the git state, the context and the plan's limits. Every colour is a token of the
// theme, which with the theme "system" comes from the terminal.
import { Plugin } from "@opencode/plugin/tui";
import type { Context } from "@opencode/plugin/tui/context";
import type { RGBA } from "@opentui/core";
import { useTerminalDimensions } from "@opentui/solid";
import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { unwatchFile, watchFile } from "node:fs";
import { localCodexLimits } from "./codex.js";
import { limitsRpc } from "./limits.js";
import type { Limit, Windows } from "./limits.js";

const alertPercent = 80;
// Contrast on the background, as in docs/status-line-colors.md.
const goodContrast = 4.5;
const leastContrast = 2.9;
const barContrast = 1.5;
const gitInterval = 5000;
const quotaInterval = 5000;
const localQuotaInterval = 60000;
const claudeProvider = "claude-agent";
const codexProvider = "openai";
const icons = {
    model: "\u{f06a9}",
    effort: "\u{f0b1d}",
    context: "\u{f035b}",
    limits: "\uf017",
    added: "\uf0fe",
    modified: "\uf14b",
    deleted: "\uf146",
};

const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

function label(context: Context, icon: keyof typeof icons, text: string) {
    return context.options.icons === false ? text : `${icons[icon]} ${text}`;
}

function luminance(color: RGBA) {
    const [r, g, b] = [color.r, color.g, color.b].map((part) =>
        part <= 0.04045 ? part / 12.92 : ((part + 0.055) / 1.055) ** 2.4,
    );
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(a: RGBA, b: RGBA) {
    const [high, low] = [luminance(a), luminance(b)].sort((x, y) => y - x);
    return (high + 0.05) / (low + 0.05);
}

function readable(
    context: Context,
    colors: RGBA[],
    ground = context.theme.background.base,
    limits = [goodContrast, leastContrast],
) {
    for (const least of limits) {
        const found = colors.find((color) => contrast(color, ground) >= least);
        if (found) return found;
    }
    return context.theme.text.base;
}

function usage(context: Context, sessionID: string) {
    const session = context.data.session.get(sessionID);
    if (!session) return;
    const all = context.data.session.message.list(sessionID);
    const revert = session.revert?.messageID;
    const end = revert ? all.findIndex((message) => message.id === revert) : all.length;
    if (end < 0) return;
    const messages = all.slice(0, end);
    const start = messages.findLastIndex(
        (message) => message.type === "compaction" && message.status === "completed",
    );
    const last = messages
        .slice(start + 1)
        .findLast((message) => message.type === "assistant" && message.tokens);
    if (last?.type !== "assistant" || !last.tokens) return;
    const { input, output, reasoning, cache } = last.tokens;
    const prompt = input + cache.read + cache.write;
    const tokens = prompt + output + reasoning;
    if (tokens <= 0) return;
    const limit = context.data.location.model
        .list(session.location)
        ?.find((model) => model.providerID === last.model.providerID && model.id === last.model.id)
        ?.limit.context;
    return {
        tokens,
        limit,
        percent: limit ? Math.round((tokens / limit) * 100) : undefined,
        cached: cache.read > 0 ? Math.round((cache.read / prompt) * 100) : undefined,
    };
}

function Bar(props: {
    context: Context;
    percent: number;
    width: number;
    ground?: RGBA;
    accent?: RGBA;
}) {
    const halves = () =>
        Math.min(props.width * 2, Math.ceil((props.percent * props.width * 2) / 100));
    const used = () => "━".repeat(Math.floor(halves() / 2)) + (halves() % 2 ? "╾" : "");
    const color = () => {
        const theme = props.context.theme;
        const colors =
            props.percent >= alertPercent
                ? [theme.text.feedback.error.base]
                : [props.accent ?? theme.markdown.link, theme.text.feedback.info.base];
        return readable(props.context, colors, props.ground, [
            goodContrast,
            leastContrast,
            barContrast,
        ]);
    };
    return (
        <text wrapMode="none" flexShrink={0} fg={props.context.theme.border.base}>
            <span style={{ fg: color() }}>{used()}</span>
            {"─".repeat(props.width - used().length)}
        </text>
    );
}

function ContextBar(props: { context: Context; sessionID: string }) {
    const size = useTerminalDimensions();
    const percent = createMemo(() => usage(props.context, props.sessionID)?.percent);
    return (
        <Show when={size().width >= 80 && percent() !== undefined}>
            <Bar
                context={props.context}
                percent={percent()!}
                width={size().width >= 110 ? 10 : 5}
            />
        </Show>
    );
}

function Changes(props: { context: Context; sessionID?: string }) {
    const size = useTerminalDimensions();
    const [files, setFiles] = createSignal<{ status: "added" | "modified" | "deleted" }[]>([]);
    let timer: ReturnType<typeof setTimeout> | undefined;
    let stopped = false;
    const poll = async () => {
        const started = Date.now();
        const location =
            (props.sessionID
                ? props.context.data.session.get(props.sessionID)?.location
                : undefined) ??
            props.context.location ??
            props.context.data.location.default();
        const result = await props.context.client.vcs
            .status({ location: { directory: location.directory } })
            .catch(() => undefined);
        if (stopped) return;
        setFiles(result?.data ? [...result.data] : []);
        timer = setTimeout(poll, Math.max(gitInterval, (Date.now() - started) * 10));
    };
    void poll();
    onCleanup(() => {
        stopped = true;
        clearTimeout(timer);
    });
    const parts = createMemo(() => {
        const feedback = props.context.theme.text.feedback;
        const count = (status: string) => files().filter((file) => file.status === status).length;
        const stats: {
            kind: "added" | "modified" | "deleted";
            sign: string;
            count: number;
            color: RGBA;
        }[] = [
            { kind: "added", sign: "+", count: count("added"), color: feedback.success.base },
            { kind: "modified", sign: "~", count: count("modified"), color: feedback.warning.base },
            { kind: "deleted", sign: "-", count: count("deleted"), color: feedback.error.base },
        ];
        return stats.filter((part) => part.count > 0);
    });
    return (
        <Show when={size().width >= 60 && parts().length > 0}>
            <box flexDirection="row" flexShrink={0} gap={1}>
                <For each={parts()}>
                    {(part) => (
                        <text wrapMode="none" fg={readable(props.context, [part.color])}>
                            {size().width >= 110 && props.context.options.icons !== false
                                ? `${icons[part.kind]} ${part.count}`
                                : `${part.sign}${part.count}`}
                        </text>
                    )}
                </For>
            </box>
        </Show>
    );
}

function ModelPanel(props: { context: Context; sessionID: string }) {
    const theme = props.context.theme;
    const selected = () => props.context.ui.model.current();
    const modelName = () => {
        const model = selected();
        const session = props.context.data.session.get(props.sessionID);
        if (!model || !session) return;
        return (
            props.context.data.location.model
                .list(session.location)
                ?.find(
                    (entry) => entry.providerID === model.providerID && entry.id === model.modelID,
                )?.name ?? model.modelID
        );
    };
    return (
        <Show when={modelName()}>
            <box marginBottom={1}>
                <text fg={theme.text.base}>
                    <b>{label(props.context, "model", modelName()!)}</b>
                </text>
                <Show when={selected()?.variant}>
                    {(variant) => (
                        <text fg={theme.text.muted}>
                            {label(props.context, "effort", `effort ${variant()}`)}
                        </text>
                    )}
                </Show>
            </box>
        </Show>
    );
}

function ContextPanel(props: { context: Context; sessionID: string }) {
    const theme = props.context.theme;
    const used = createMemo(() => usage(props.context, props.sessionID));
    const cost = () => props.context.data.session.cost(props.sessionID);
    const count = (value: number) => value.toLocaleString("en-US");
    return (
        <Show when={used() || cost() > 0}>
            <box>
                <text fg={theme.text.base}>
                    <b>{label(props.context, "context", "Context")}</b>
                </text>
                <Show when={used()}>
                    {(value) => (
                        <>
                            <Show when={value().percent !== undefined}>
                                <box flexDirection="row" gap={1}>
                                    <Bar
                                        context={props.context}
                                        percent={value().percent!}
                                        width={20}
                                        ground={theme.background.raised.base}
                                    />
                                    <text fg={theme.text.muted}>{value().percent}% used</text>
                                </box>
                            </Show>
                            <text fg={theme.text.muted}>
                                {count(value().tokens)}
                                {value().limit ? ` of ${count(value().limit!)}` : ""} tokens
                            </text>
                            <Show when={value().cached !== undefined}>
                                <text fg={theme.text.muted}>{value().cached}% cached</text>
                            </Show>
                        </>
                    )}
                </Show>
                <Show when={cost() > 0}>
                    <text fg={theme.text.muted}>{money.format(cost())} spent</text>
                </Show>
            </box>
        </Show>
    );
}

type Limits = Windows & { time: number };

function readLimit(value: any): Limit | undefined {
    if (typeof value?.utilization !== "number" || typeof value?.resetsAt !== "number") return;
    return { percent: Math.round(value.utilization * 100), resets: value.resetsAt * 1000 };
}

function timeLeft(milliseconds: number) {
    const minutes = Math.floor(milliseconds / 60000);
    const hours = Math.floor(minutes / 60);
    if (hours >= 24) return `${Math.floor(hours / 24)}d ${hours % 24}h`;
    if (hours > 0) return `${hours}h ${minutes % 60}m`;
    return `${minutes}m`;
}

function createLimits(context: Context) {
    const [saved, save] = context.storage.store<Limits>("limits", { initial: { time: 0 } });
    const [codex, setCodex] = createSignal<Windows>({});
    const [local, setLocal] = createSignal<Windows>({});
    const [allowLocal, setAllowLocal] = createSignal(false);
    const [now, setNow] = createSignal(Date.now());
    const lifetime = new AbortController();
    const timer = setInterval(() => setNow(Date.now()), 30000);
    const rpc = context.client.rpc(limitsRpc);
    let nextLocalQuery = 0;
    const available = (limits: Windows, time: number) =>
        (limits.fiveHour?.resets ?? 0) > time || (limits.weekly?.resets ?? 0) > time;
    const Source = () => {
        const sessionID = createMemo(() => {
            const route = context.ui.router.current();
            return route.type === "session" ? route.sessionID : undefined;
        });
        const directory = createMemo(() => {
            const id = sessionID();
            return id ? context.data.session.get(id)?.location.directory : undefined;
        });
        const provider = createMemo(() => context.ui.model.current()?.providerID);
        createEffect(() => {
            const id = sessionID();
            if (!id) return;
            const last = context.data.session.message
                .list(id)
                .findLast(
                    (message) =>
                        message.type === "assistant" &&
                        message.model.providerID === claudeProvider &&
                        (message.native as any)?.rateLimit?.unifiedWindows,
                );
            if (last?.type !== "assistant" || last.time.created <= saved.time) return;
            const windows = (last.native as any).rateLimit.unifiedWindows;
            const next = {
                time: last.time.created,
                fiveHour: readLimit(windows.five_hour),
                weekly: readLimit(windows.seven_day),
            };
            save((draft) => {
                Object.assign(draft, next);
            }).catch(() => {});
        });
        createEffect(() => {
            const id = sessionID();
            const location = directory();
            setCodex({});
            setAllowLocal(false);
            if (!id || !location || provider() !== codexProvider) return;
            const sessionLocation = { directory: location };
            if (context.options.codexFallback !== false) {
                void context.data.location.integration.sync(sessionLocation).catch(() => {});
            }
            const controller = new AbortController();
            let timeout: ReturnType<typeof setTimeout>;
            const refresh = async () => {
                const limits = await rpc
                    .limits(
                        { sessionID: id },
                        {
                            location: { directory: location },
                            signal: controller.signal,
                        },
                    )
                    .catch(() => ({}));
                if (controller.signal.aborted) return;
                setCodex(limits);
                const time = Date.now();
                const allow =
                    context.options.codexFallback !== false &&
                    context.data.location.integration
                        .list(sessionLocation)
                        ?.find((integration) => integration.id === codexProvider)
                        ?.connections.some(
                            (connection) =>
                                connection.type === "credential" && connection.method === "oauth",
                        ) === true;
                setAllowLocal(allow);
                if (allow && !available(limits, time) && time >= nextLocalQuery) {
                    nextLocalQuery = time + localQuotaInterval;
                    void localCodexLimits(lifetime.signal)
                        .catch(() => ({}))
                        .then((windows) => {
                            if (lifetime.signal.aborted) return;
                            setLocal(windows);
                            setNow(Date.now());
                        });
                }
                timeout = setTimeout(refresh, quotaInterval);
            };
            void refresh();
            onCleanup(() => {
                controller.abort();
                clearTimeout(timeout);
            });
        });
        return null;
    };
    const list = () => {
        const provider = context.ui.model.current()?.providerID;
        const fallback = provider === codexProvider && allowLocal() && !available(codex(), now());
        const limits =
            provider === claudeProvider
                ? saved
                : provider === codexProvider
                  ? fallback
                      ? local()
                      : codex()
                  : {};
        return [
            { name: "5-hour", limit: limits.fiveHour },
            { name: "weekly", limit: limits.weekly },
        ].flatMap(({ name, limit }) =>
            limit && limit.resets > now()
                ? [{ name, percent: limit.percent, left: timeLeft(limit.resets - now()), fallback }]
                : [],
        );
    };
    return {
        Source,
        list,
        stop() {
            clearInterval(timer);
            lifetime.abort();
        },
    };
}

type LimitList = ReturnType<typeof createLimits>["list"];

function limitAccent(context: Context, name: string) {
    return name === "5-hour"
        ? context.theme.text.feedback.success.base
        : context.theme.markdown.link;
}

function limitText(context: Context, percent: number, ground?: RGBA) {
    return percent >= alertPercent
        ? readable(context, [context.theme.text.feedback.error.base], ground)
        : context.theme.text.muted;
}

function LimitLine(props: { context: Context; list: LimitList; home?: boolean }) {
    const size = useTerminalDimensions();
    const theme = props.context.theme;
    const meters = () => !props.home && size().width >= 185;
    const resets = () => !props.home && size().width >= 215;
    const shown = () => {
        if (props.home || size().width >= 150) return props.list();
        return size().width >= 100 ? props.list().filter((limit) => limit.name === "weekly") : [];
    };
    return (
        <Show when={shown().length > 0}>
            <box flexDirection="row" flexShrink={0} gap={2}>
                <For each={shown()}>
                    {(limit, index) => (
                        <box flexDirection="row" flexShrink={0} gap={1}>
                            <Show when={meters() && index() > 0}>
                                <text wrapMode="none" fg={theme.text.muted}>
                                    /
                                </text>
                            </Show>
                            <text wrapMode="none" fg={theme.text.muted}>
                                {index() === 0 && limit.fallback
                                    ? `Codex ${limit.name}`
                                    : size().width >= 150 && index() === 0
                                      ? label(props.context, "limits", limit.name)
                                      : limit.name}
                            </text>
                            <Show when={meters()}>
                                <Bar
                                    context={props.context}
                                    percent={limit.percent}
                                    width={5}
                                    accent={limitAccent(props.context, limit.name)}
                                />
                            </Show>
                            <text wrapMode="none" fg={limitText(props.context, limit.percent)}>
                                <b>{limit.percent}%</b>
                                <Show when={resets()}>
                                    <span style={{ fg: theme.text.muted }}> · {limit.left}</span>
                                </Show>
                            </text>
                        </box>
                    )}
                </For>
            </box>
        </Show>
    );
}

function LimitPanel(props: { context: Context; list: LimitList }) {
    const theme = props.context.theme;
    return (
        <Show when={props.list().length > 0}>
            <box marginTop={1}>
                <text fg={theme.text.base}>
                    <b>
                        {label(
                            props.context,
                            "limits",
                            props.list()[0]?.fallback ? "Limits · local Codex" : "Limits",
                        )}
                    </b>
                </text>
                <For each={props.list()}>
                    {(limit) => (
                        <>
                            <text fg={theme.text.muted}>
                                {limit.name} · resets in {limit.left}
                            </text>
                            <box flexDirection="row" gap={1}>
                                <Bar
                                    context={props.context}
                                    percent={limit.percent}
                                    width={20}
                                    ground={theme.background.raised.base}
                                    accent={limitAccent(props.context, limit.name)}
                                />
                                <text
                                    fg={limitText(
                                        props.context,
                                        limit.percent,
                                        theme.background.raised.base,
                                    )}
                                >
                                    <b>{limit.percent}%</b> used
                                </text>
                            </box>
                        </>
                    )}
                </For>
            </box>
        </Show>
    );
}

// OpenCode reads the terminal's colours when it starts, not at each new theme. It
// takes them over whenever they are read again, which this does when
// kitty/palette_watcher.py writes new ones and when the terminal gets the focus.
function followTerminal(context: Context) {
    const { KITTY_PID, KITTY_WINDOW_ID, XDG_RUNTIME_DIR } = process.env;
    const refresh = () => {
        if (context.renderer.paletteDetectionStatus === "detecting") return;
        context.renderer.clearPaletteCache();
        context.renderer.getPalette({ size: 16 }).catch(() => {});
    };
    context.renderer.on("focus", refresh);
    const file =
        KITTY_PID && KITTY_WINDOW_ID && XDG_RUNTIME_DIR
            ? `${XDG_RUNTIME_DIR}/terminal-palette-${KITTY_PID}-${KITTY_WINDOW_ID}`
            : undefined;
    if (file) watchFile(file, { interval: 1000 }, refresh);
    return () => {
        context.renderer.off("focus", refresh);
        if (file) unwatchFile(file, refresh);
    };
}

export default Plugin.define({
    id: "terminal-status",
    setup(context) {
        const limits = createLimits(context);
        context.ui.slot({ append: "app", render: () => <limits.Source /> });
        context.ui.slot({
            append: "home.footer.status",
            render: () => <LimitLine context={context} list={limits.list} home />,
        });
        context.ui.slot({
            append: "prompt.footer.status",
            render: (input) => (
                <Show when={input.mode === "normal"}>
                    <Changes context={context} sessionID={input.sessionID} />
                </Show>
            ),
        });
        context.ui.slot({
            append: "prompt.footer.file",
            render: (input) => (
                <Show when={input.mode === "normal" && input.sessionID}>
                    {(sessionID) => (
                        <>
                            <LimitLine context={context} list={limits.list} />
                            <ContextBar context={context} sessionID={sessionID()} />
                        </>
                    )}
                </Show>
            ),
        });
        context.ui.slot({
            prepend: "sidebar.content",
            render: (input) => (
                <>
                    <ModelPanel context={context} sessionID={input.sessionID} />
                    <ContextPanel context={context} sessionID={input.sessionID} />
                    <LimitPanel context={context} list={limits.list} />
                </>
            ),
        });
        const unfollow = followTerminal(context);
        return () => {
            unfollow();
            limits.stop();
        };
    },
});
