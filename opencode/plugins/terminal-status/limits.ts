import { Rpc } from "@opencode/plugin/rpc";

export type Limit = { percent: number; resets: number };
export type Windows = { fiveHour?: Limit; weekly?: Limit };

const fiveHourMinutes = 5 * 60;
const weeklyMinutes = 7 * 24 * 60;

export type CodexWindow = { used_percent?: unknown; reset_at?: unknown; window_minutes?: unknown };

export function readWindows(windows: (CodexWindow | null | undefined)[]): Windows {
    const limits: Windows = {};
    for (const window of windows) {
        if (!window) continue;
        const { used_percent, reset_at, window_minutes } = window;
        if (
            typeof used_percent !== "number" ||
            !Number.isFinite(used_percent) ||
            used_percent < 0 ||
            used_percent > 100 ||
            typeof reset_at !== "number" ||
            !Number.isSafeInteger(reset_at) ||
            reset_at <= 0
        ) {
            continue;
        }
        const limit = { percent: Math.round(used_percent), resets: reset_at * 1000 };
        if (window_minutes === fiveHourMinutes) limits.fiveHour = limit;
        if (window_minutes === weeklyMinutes) limits.weekly = limit;
    }
    return limits;
}

const windowSchema = {
    type: "object",
    properties: { percent: { type: "number" }, resets: { type: "number" } },
    required: ["percent", "resets"],
    additionalProperties: false,
} as const;

export const limitsRpc = Rpc.define({
    id: "terminal-status",
    methods: {
        limits: {
            input: {
                type: "object",
                properties: { sessionID: { type: "string" } },
                required: ["sessionID"],
                additionalProperties: false,
            },
            output: {
                type: "object",
                properties: { fiveHour: windowSchema, weekly: windowSchema },
                additionalProperties: false,
            },
        },
    },
    events: {},
});
