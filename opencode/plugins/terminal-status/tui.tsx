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

const alertPercent = 80;
// Contrast on the background, as in docs/status-line-colors.md.
const goodContrast = 4.5;
const leastContrast = 2.9;
const barContrast = 1.5;
const gitInterval = 5000;
// The provider that runs Claude Code and passes on the limits of its plan.
const limitProvider = "claude-agent";

const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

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

function Bar(props: { context: Context; percent: number; width: number; ground?: RGBA }) {
    const halves = () =>
        Math.min(props.width * 2, Math.ceil((props.percent * props.width * 2) / 100));
    const used = () => "━".repeat(Math.floor(halves() / 2)) + (halves() % 2 ? "╾" : "");
    const color = () => {
        const theme = props.context.theme;
        const colors =
            props.percent >= alertPercent
                ? [theme.text.feedback.error.base]
                : [theme.markdown.link, theme.text.feedback.info.base];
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
        return [
            { sign: "+", count: count("added"), color: feedback.success.base },
            { sign: "~", count: count("modified"), color: feedback.warning.base },
            { sign: "-", count: count("deleted"), color: feedback.error.base },
        ].filter((part) => part.count > 0);
    });
    return (
        <Show when={size().width >= 60 && parts().length > 0}>
            <box flexDirection="row" flexShrink={0} gap={1}>
                <For each={parts()}>
                    {(part) => (
                        <text
                            wrapMode="none"
                            fg={readable(props.context, [part.color])}
                        >{`${part.sign}${part.count}`}</text>
                    )}
                </For>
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
                    <b>Context</b>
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

type Limit = { percent: number; resets: number };
type Limits = { time: number; fiveHour?: Limit; weekly?: Limit };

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
    const [now, setNow] = createSignal(Date.now());
    const timer = setInterval(() => setNow(Date.now()), 30000);
    const Source = () => {
        createEffect(() => {
            const route = context.ui.router.current();
            if (route.type !== "session") return;
            const last = context.data.session.message
                .list(route.sessionID)
                .findLast(
                    (message) =>
                        message.type === "assistant" &&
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
        return null;
    };
    const list = () => {
        if (context.ui.model.current()?.providerID !== limitProvider) return [];
        return [
            { name: "5-hour", limit: saved.fiveHour },
            { name: "weekly", limit: saved.weekly },
        ].flatMap(({ name, limit }) =>
            limit && limit.resets > now()
                ? [{ name, percent: limit.percent, left: timeLeft(limit.resets - now()) }]
                : [],
        );
    };
    return { Source, list, stop: () => clearInterval(timer) };
}

type LimitList = ReturnType<typeof createLimits>["list"];

function LimitLine(props: { context: Context; list: LimitList; home?: boolean }) {
    const size = useTerminalDimensions();
    const theme = props.context.theme;
    const shown = () => {
        if (props.home || size().width >= 150) return props.list();
        return size().width >= 100 ? props.list().filter((limit) => limit.name === "weekly") : [];
    };
    return (
        <Show when={shown().length > 0}>
            <box flexDirection="row" flexShrink={0} gap={2}>
                <For each={shown()}>
                    {(limit) => (
                        <text wrapMode="none" fg={theme.text.muted}>
                            {limit.name}{" "}
                            <span
                                style={{
                                    fg:
                                        limit.percent >= alertPercent
                                            ? readable(props.context, [
                                                  theme.text.feedback.error.base,
                                              ])
                                            : theme.text.muted,
                                }}
                            >
                                {limit.percent}%
                            </span>
                        </text>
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
                    <b>Limits</b>
                </text>
                <For each={props.list()}>
                    {(limit) => (
                        <>
                            <box flexDirection="row" gap={1}>
                                <Bar
                                    context={props.context}
                                    percent={limit.percent}
                                    width={20}
                                    ground={theme.background.raised.base}
                                />
                                <text fg={theme.text.muted}>{limit.percent}% used</text>
                            </box>
                            <text fg={theme.text.muted}>
                                {limit.name}, resets in {limit.left}
                            </text>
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
