// MiniHomeMusic 语音插件示例（仅供了解最基本写法）
//
// 安装测试：进入「系统设置 → 语音插件」，点击“新增”或“上传插件文件”选择本脚本，
// 在插件配置中可按需填写“问候语”，然后启用插件，在“测试语音指令”中分别输入：
//   你好小助手
//   示例前缀 你好
//   计算3+5
//
// 完整的字段、ctx 辅助方法和限制说明见同目录 README.md 开发说明。
// 需要在线检查更新时，在 module.exports 顶层声明 update_check_url（版本清单或最新脚本地址）。

module.exports = {
  name: "示例语音插件",
  version: "1.0.0",
  // update_check_url: "https://example.com/voice-plugins/simple-example.json",
  author: "MiniHomeMusic",
  description: "演示语音插件的基本结构：配置项、固定口令、前缀口令、正则口令和返回值",
  timeout_ms: 10000,
  help: {
    intro: "这是一个最简单的语音插件示例，用来演示如何声明配置项、匹配口令并返回语音播报内容。",
    sections: [
      {
        title: "可以怎么说",
        items: [
          "你好小助手 / 打个招呼：读取“问候语”配置项并返回一句问候。",
          "示例前缀 任意内容：演示前缀匹配，ctx.arg 会得到“任意内容”。",
          "计算3+5：演示正则匹配，匹配结果会通过 handler 的第二个参数传入。"
        ]
      }
    ]
  },
  userVariables: [
    {
      key: "greeting",
      name: "问候语",
      hint: "例如：你好呀",
      type: "text",
      group: "示例配置"
    }
  ],
  commands: [
    {
      id: "greet",
      description: "向小助手打招呼",
      match: ["你好小助手", "打个招呼"],
      examples: ["你好小助手", "打个招呼"],
      handler(ctx) {
        const greeting = ctx.config.greeting || "你好";
        const deviceName = (ctx.device && ctx.device.name) || "未知设备";
        return greeting + "，我是" + ctx.plugin.name + "，当前来自：" + deviceName;
      }
    },
    {
      id: "prefix",
      description: "演示前缀匹配，把“示例前缀”后面的内容原样返回",
      prefix: "示例前缀",
      examples: ["示例前缀 你好"],
      handler(ctx) {
        return "收到参数：" + (ctx.arg || "（空）");
      }
    },
    {
      id: "calc",
      description: "演示正则匹配：计算两个整数相加",
      match: /^计算(\d+)\+(\d+)$/,
      examples: ["计算3+5"],
      handler(ctx, match) {
        return "计算结果是 " + (Number(match[1]) + Number(match[2]));
      }
    }
  ]
};
