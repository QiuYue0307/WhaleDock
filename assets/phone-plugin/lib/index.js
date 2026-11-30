// 手机操控工具：把读屏与点按暴露给模型
//
// 动作由鲸坞的无障碍服务执行。应用在开启「允许引擎调用」后会起一个只监听
// 127.0.0.1 的桥，并把端口与一次性口令写进 $HOME/.whaledock/phone_bridge；
// 这里读同一个文件，带口令调用桥上的接口。文件不存在或调用失败都按失败返回。
import { defineTool } from "@deepseek-ai/dsh-tools";
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";

const name = "tool-phone";
const inject = ["tools"];

const BRIDGE_FILE = join(homedir(), ".whaledock", "phone_bridge");

async function bridge() {
  const text = await readFile(BRIDGE_FILE, "utf8");
  const info = JSON.parse(text);
  if (!info.port || !info.token) throw new Error("phone bridge is not configured");
  return { base: `http://127.0.0.1:${info.port}`, token: info.token };
}

async function call(path, body) {
  const { base, token } = await bridge();
  const resp = await fetch(base + path, {
    method: body === undefined ? "GET" : "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Whaledock-Token": token,
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!resp.ok) throw new Error(`phone bridge returned HTTP ${resp.status}`);
  return await resp.json();
}

const SCREEN_DESCRIPTION =
  "Read the visible Android screen: each line is an on-screen label, whether it is tappable, and its center coordinates. Use it before choosing a tap target; coordinates are in screen pixels.";
const TAP_DESCRIPTION =
  "Tap one point on the Android screen, in screen pixels. Get the point from phone_screen first.";
const SWIPE_DESCRIPTION =
  "Swipe on the Android screen from one point to another, in screen pixels.";
const GLOBAL_DESCRIPTION =
  "Perform one global navigation action on Android: back, home, or recents.";
const TYPE_DESCRIPTION =
  "Type text into the currently focused input field on Android. Focus the field first (tap it), then type.";
const WAIT_DESCRIPTION =
  "Wait a moment for the screen to settle after an action, then read it again.";

function register(ctx) {
  ctx.tools.register(defineTool({
    name: "phone_screen",
    description: SCREEN_DESCRIPTION,
    parameters: {},
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: {
          screen: { type: "string", required: true, description: "Readable screen outline." },
        },
      },
    },
    async execute() {
      return await call("/screen");
    },
    presentCall: () => "Read phone screen",
  }));

  ctx.tools.register(defineTool({
    name: "phone_tap",
    description: TAP_DESCRIPTION,
    parameters: {
      x: { type: "number", required: true, description: "Horizontal pixel coordinate." },
      y: { type: "number", required: true, description: "Vertical pixel coordinate." },
    },
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: { ok: { type: "boolean", required: true } },
      },
    },
    async execute(args) {
      return await call("/tap", { x: args.x, y: args.y });
    },
    presentCall: (args) => `Tap phone at (${Math.round(args.x)}, ${Math.round(args.y)})`,
  }));

  ctx.tools.register(defineTool({
    name: "phone_swipe",
    description: SWIPE_DESCRIPTION,
    parameters: {
      x1: { type: "number", required: true, description: "Start horizontal coordinate." },
      y1: { type: "number", required: true, description: "Start vertical coordinate." },
      x2: { type: "number", required: true, description: "End horizontal coordinate." },
      y2: { type: "number", required: true, description: "End vertical coordinate." },
    },
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: { ok: { type: "boolean", required: true } },
      },
    },
    async execute(args) {
      return await call("/swipe", { x1: args.x1, y1: args.y1, x2: args.x2, y2: args.y2 });
    },
    presentCall: () => "Swipe phone screen",
  }));

  ctx.tools.register(defineTool({
    name: "phone_global",
    description: GLOBAL_DESCRIPTION,
    parameters: {
      action: {
        type: "string",
        required: true,
        enum: ["back", "home", "recents"],
        description: "Which global action to perform.",
      },
    },
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: { ok: { type: "boolean", required: true } },
      },
    },
    async execute(args) {
      return await call("/global", { action: args.action });
    },
    presentCall: (args) => `Phone ${args.action}`,
  }));

  ctx.tools.register(defineTool({
    name: "phone_type",
    description: TYPE_DESCRIPTION,
    parameters: {
      text: { type: "string", required: true, description: "Text to type." },
    },
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: { ok: { type: "boolean", required: true } },
      },
    },
    async execute(args) {
      return await call("/type", { text: args.text });
    },
    presentCall: () => "Type on phone",
  }));

  ctx.tools.register(defineTool({
    name: "phone_wait",
    description: WAIT_DESCRIPTION,
    parameters: {
      seconds: { type: "number", description: "How long to wait, at most 5 seconds." },
    },
    output: {
      schema: {
        type: "object",
        additionalProperties: true,
        properties: { screen: { type: "string", required: true } },
      },
    },
    async execute(args) {
      const ms = Math.min(Math.max((args.seconds ?? 1) * 1000, 100), 5000);
      await new Promise((resolve) => setTimeout(resolve, ms));
      return await call("/screen");
    },
    presentCall: () => "Wait for phone screen",
  }));
}

export { apply, inject, name };

function apply(ctx) {
  register(ctx);
}
