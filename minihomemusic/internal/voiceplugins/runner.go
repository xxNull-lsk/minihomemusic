package voiceplugins

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/dop251/goja"

	"minihomemusic/internal/mihome"
	"minihomemusic/internal/redact"
)

const (
	defaultHelperTimeout = 15 * time.Second
	pluginLoadTimeout    = 5 * time.Second
)

type pluginMeta struct {
	Name           string
	Version        string
	Author         string
	Description    string
	UpdateCheckURL string
	Help           *HelpInfo
	Timeout        time.Duration
	Variables      []UserVariable
	ConfigActions  []string
	Commands       []CommandInfo
}

type compiledCommand struct {
	ID          string
	Description string
	examples    []string
	exact       []string
	prefixes    []string
	regexps     []*regexp.Regexp
	matchLabels []string
	handler     goja.Callable
}

type pluginRuntime struct {
	pluginID     string
	fallbackName string
	script       string
	compileErr   error

	vm            *goja.Runtime
	def           *goja.Object
	meta          pluginMeta
	commands      []compiledCommand
	configActions map[string]goja.Callable
	matcher       goja.Callable
	mu            sync.Mutex
}

type compiledScript struct {
	vm            *goja.Runtime
	def           *goja.Object
	meta          pluginMeta
	commands      []compiledCommand
	configActions map[string]goja.Callable
	matcher       goja.Callable
}

// NormalizeQuery applies the same wake-word/punctuation cleanup used by the
// built-in voice command parser.
func NormalizeQuery(query string) string {
	q := strings.TrimSpace(query)
	q = strings.Trim(q, "。！？!?，,.;；:：\"“”‘’ ")
	for _, wake := range []string{"小爱同学", "小爱音箱"} {
		if strings.HasPrefix(q, wake) {
			q = strings.TrimSpace(strings.TrimPrefix(q, wake))
			q = strings.TrimLeft(q, "，,。. ")
		}
	}
	for _, polite := range []string{"请帮我", "帮我", "请", "麻烦"} {
		if strings.HasPrefix(q, polite) {
			q = strings.TrimSpace(strings.TrimPrefix(q, polite))
			break
		}
	}
	return strings.TrimSpace(q)
}

func compilePluginRuntime(pluginID, fallbackName, script string, logger *slog.Logger, values map[string]string) (*pluginRuntime, error) {
	rt := &pluginRuntime{
		pluginID:     pluginID,
		fallbackName: fallbackName,
		script:       script,
	}
	compiled, err := compileScript(pluginID, fallbackName, script, logger, values)
	if err != nil {
		rt.compileErr = err
		return rt, err
	}
	rt.vm = compiled.vm
	rt.def = compiled.def
	rt.meta = compiled.meta
	rt.commands = compiled.commands
	rt.configActions = compiled.configActions
	rt.matcher = compiled.matcher
	return rt, nil
}

func compileScript(pluginID, fallbackName, script string, logger *slog.Logger, values map[string]string) (*compiledScript, error) {
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	vm := goja.New()
	_ = vm.Set("__vp_log", func(call goja.FunctionCall) goja.Value {
		msg := redact.Text(redact.ReplaceValues(formatJSArgs(call.Arguments), values))
		if len(msg) > 2048 {
			msg = msg[:2048]
		}
		logger.Info("语音插件控制台", "plugin_id", pluginID, "message", msg)
		return goja.Undefined()
	})
	prelude := `
var console = {
  log: function() { __vp_log.apply(null, arguments); },
  info: function() { __vp_log.apply(null, arguments); },
  warn: function() { __vp_log.apply(null, arguments); },
  error: function() { __vp_log.apply(null, arguments); }
};
var require = function(name) {
  throw new Error("语音插件不支持 require 或 Node.js 模块，请使用 ctx.exec / ctx.http / ctx.log");
};
var module = { exports: {} };
var exports = module.exports;
`
	loadCtx, cancel := context.WithTimeout(context.Background(), pluginLoadTimeout)
	defer cancel()
	if _, err := runInterruptible(vm, loadCtx, func() (goja.Value, error) {
		return vm.RunString(prelude)
	}); err != nil {
		return nil, fmt.Errorf("初始化语音插件运行环境失败: %w", cleanJSError(err))
	}
	resultVal, err := runInterruptible(vm, loadCtx, func() (goja.Value, error) {
		return vm.RunString(script)
	})
	if err != nil {
		if loadCtx.Err() != nil {
			return nil, fmt.Errorf("执行语音插件脚本超时或已取消: %w", loadCtx.Err())
		}
		return nil, fmt.Errorf("解析语音插件脚本失败: %w", cleanJSError(err))
	}

	moduleObj, ok := vm.Get("module").(*goja.Object)
	if !ok {
		return nil, errors.New("语音插件脚本未正确初始化 module")
	}
	exported := moduleObj.Get("exports")
	defObj, _ := exported.(*goja.Object)
	if defObj == nil || (defObj.ClassName() != "Array" && len(defObj.Keys()) == 0) {
		if alt, ok := resultVal.(*goja.Object); ok && (alt.ClassName() == "Array" || len(alt.Keys()) > 0) {
			defObj = alt
		}
	}
	if defObj == nil {
		return nil, errors.New("语音插件必须通过 module.exports 导出对象（例如 module.exports = { commands: [...] }）")
	}
	switch defObj.ClassName() {
	case "Array":
		wrapper := vm.NewObject()
		_ = wrapper.Set("commands", defObj)
		defObj = wrapper
	case "Object":
	case "Function":
		return nil, errors.New("语音插件导出内容必须是对象而不是函数")
	default:
		return nil, fmt.Errorf("语音插件导出内容类型无效: %s", defObj.ClassName())
	}

	meta := pluginMeta{
		Name:        firstNonEmpty(jsStringProp(defObj, "name"), fallbackName),
		Version:     jsStringProp(defObj, "version"),
		Author:      jsStringProp(defObj, "author"),
		Description: jsStringProp(defObj, "description"),
		Timeout:     defaultTimeout,
	}
	if rawCheckURL := jsStringProp(defObj, "updateCheckUrl"); rawCheckURL != "" {
		checkURL, err := normalizeUpdateCheckURL(rawCheckURL)
		if err != nil {
			return nil, fmt.Errorf("updateCheckUrl 无效：%w", err)
		}
		meta.UpdateCheckURL = checkURL
	}
	timeoutMS, hasTimeout := jsIntProp(defObj, "timeoutMs")
	if hasTimeout && timeoutMS > 0 {
		meta.Timeout = clampDuration(time.Duration(timeoutMS)*time.Millisecond, 100*time.Millisecond, maxTimeout)
	}
	meta.Variables = parseUserVariables(defObj)
	meta.Help = parseHelp(defObj)
	configActions, actionNames, err := compileConfigActions(defObj)
	if err != nil {
		return nil, err
	}
	meta.ConfigActions = actionNames
	var matcher goja.Callable
	if raw := defObj.Get("matchQuery"); !isNullish(raw) {
		fn, ok := goja.AssertFunction(raw)
		if !ok {
			return nil, errors.New("matchQuery 必须是函数")
		}
		matcher = fn
	}

	commands, err := compileCommands(defObj, vm, logger)
	if err != nil {
		return nil, err
	}
	if len(commands) == 0 {
		return nil, errors.New("语音插件未定义任何语音指令（commands 或 handler）")
	}
	usedIDs := make(map[string]struct{}, len(commands))
	for i := range commands {
		baseID := strings.TrimSpace(commands[i].ID)
		if baseID == "" {
			baseID = fmt.Sprintf("cmd-%d", i+1)
		}
		id := baseID
		for n := 2; ; n++ {
			if _, exists := usedIDs[id]; !exists {
				break
			}
			id = fmt.Sprintf("%s-%d", baseID, n)
		}
		usedIDs[id] = struct{}{}
		commands[i].ID = id
		meta.Commands = append(meta.Commands, CommandInfo{
			ID:          id,
			Description: commands[i].Description,
			Match:       strings.Join(commands[i].matchLabels, "；"),
			Examples:    append([]string(nil), commands[i].examples...),
		})
	}

	return &compiledScript{
		vm:            vm,
		def:           defObj,
		meta:          meta,
		commands:      commands,
		configActions: configActions,
		matcher:       matcher,
	}, nil
}

func compileConfigActions(defObj *goja.Object) (map[string]goja.Callable, []string, error) {
	raw := defObj.Get("configActions")
	if isNullish(raw) {
		return nil, nil, nil
	}
	obj, ok := raw.(*goja.Object)
	if !ok || obj.ClassName() != "Object" {
		return nil, nil, errors.New("configActions 必须是对象，例如 { list_devices(ctx) { ... } }")
	}
	actions := make(map[string]goja.Callable)
	names := make([]string, 0)
	for _, key := range obj.Keys() {
		name := strings.TrimSpace(key)
		if name == "" || len(name) > 64 {
			return nil, nil, fmt.Errorf("configActions 包含无效的操作名 %q", key)
		}
		fn, ok := goja.AssertFunction(obj.Get(key))
		if !ok {
			return nil, nil, fmt.Errorf("configActions.%s 必须是函数", name)
		}
		if _, dup := actions[name]; dup {
			continue
		}
		actions[name] = fn
		names = append(names, name)
	}
	sort.Strings(names)
	return actions, names, nil
}

const (
	maxHelpSections   = 12
	maxHelpItems      = 20
	maxHelpTextRunes  = 2000
	maxHelpIntroRunes = 3000
)

func parseHelp(defObj *goja.Object) *HelpInfo {
	if defObj == nil {
		return nil
	}
	raw := defObj.Get("help")
	if isNullish(raw) {
		return nil
	}
	obj, ok := raw.(*goja.Object)
	if !ok || obj.ClassName() != "Object" {
		return nil
	}
	help := &HelpInfo{Intro: limitHelpText(jsStringProp(obj, "intro"), maxHelpIntroRunes)}
	sectionsVal := obj.Get("sections")
	sectionsObj, ok := sectionsVal.(*goja.Object)
	if !ok || sectionsObj.ClassName() != "Array" {
		if help.Intro == "" {
			return nil
		}
		return help
	}
	length := int(sectionsObj.Get("length").ToInteger())
	for i := 0; i < length && len(help.Sections) < maxHelpSections; i++ {
		item, ok := sectionsObj.Get(strconv.Itoa(i)).(*goja.Object)
		if !ok || item.ClassName() != "Object" {
			continue
		}
		section := HelpSection{
			Title: limitHelpText(jsStringProp(item, "title"), 120),
			Items: parseHelpItems(item.Get("items")),
		}
		if section.Title == "" && len(section.Items) == 0 {
			continue
		}
		help.Sections = append(help.Sections, section)
	}
	if help.Intro == "" && len(help.Sections) == 0 {
		return nil
	}
	return help
}

func parseHelpItems(raw goja.Value) []string {
	if isNullish(raw) {
		return nil
	}
	out := make([]string, 0)
	if obj, ok := raw.(*goja.Object); ok {
		if obj.ClassName() == "Array" {
			length := int(obj.Get("length").ToInteger())
			for i := 0; i < length && len(out) < maxHelpItems; i++ {
				if text := limitHelpText(jsStringValue(obj.Get(strconv.Itoa(i))), maxHelpTextRunes); text != "" {
					out = append(out, text)
				}
			}
			return out
		}
	}
	if text := limitHelpText(jsStringValue(raw), maxHelpTextRunes); text != "" {
		return []string{text}
	}
	return nil
}

func jsStringValue(value goja.Value) string {
	if isNullish(value) {
		return ""
	}
	s, _ := value.Export().(string)
	return strings.TrimSpace(s)
}

func limitHelpText(value string, maxRunes int) string {
	s := strings.TrimSpace(value)
	if s == "" {
		return ""
	}
	runes := []rune(s)
	if len(runes) > maxRunes {
		return string(runes[:maxRunes]) + "…"
	}
	return s
}

func parseUserVariables(defObj *goja.Object) []UserVariable {
	raw := defObj.Get("userVariables")
	if isNullish(raw) {
		raw = defObj.Get("variables")
	}
	if isNullish(raw) {
		return nil
	}
	obj, ok := raw.(*goja.Object)
	if !ok || obj.ClassName() != "Array" {
		return nil
	}
	length := int(obj.Get("length").ToInteger())
	out := make([]UserVariable, 0, length)
	seen := make(map[string]struct{}, length)
	for i := 0; i < length && len(out) < 64; i++ {
		item, ok := obj.Get(strconv.Itoa(i)).(*goja.Object)
		if !ok {
			continue
		}
		key := jsStringProp(item, "key")
		if key == "" || len(key) > 128 {
			continue
		}
		if _, dup := seen[key]; dup {
			continue
		}
		seen[key] = struct{}{}
		typ := strings.ToLower(jsStringProp(item, "type"))
		switch typ {
		case "password", "textarea", "text":
		default:
			typ = "text"
		}
		out = append(out, UserVariable{
			Key:   key,
			Name:  firstNonEmpty(jsStringProp(item, "name"), key),
			Hint:  jsStringProp(item, "hint"),
			Type:  typ,
			Group: jsStringProp(item, "group"),
		})
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func compileCommands(defObj *goja.Object, vm *goja.Runtime, logger *slog.Logger) ([]compiledCommand, error) {
	cmdVal := defObj.Get("commands")
	var out []compiledCommand
	if isNullish(cmdVal) {
		if fn, ok := goja.AssertFunction(defObj.Get("handler")); ok {
			cmd, err := newCommand(fn, "", "", fmt.Sprintf("cmd-%d", len(out)+1))
			if err != nil {
				return nil, err
			}
			if v := defObj.Get("match"); !isNullish(v) {
				if err := addMatchValue(&cmd, v, vm); err != nil {
					return nil, fmt.Errorf("语音指令 #%d: %w", len(out)+1, err)
				}
			}
			if v := defObj.Get("prefix"); !isNullish(v) {
				if err := addPrefixValue(&cmd, v); err != nil {
					return nil, fmt.Errorf("语音指令 #%d: %w", len(out)+1, err)
				}
			}
			if len(cmd.exact)+len(cmd.prefixes)+len(cmd.regexps) == 0 {
				return nil, errors.New("顶层语音指令缺少 match 或 prefix")
			}
			cmd.examples = parseCommandExamples(defObj)
			out = append(out, cmd)
		}
		return out, nil
	}
	cmdsObj, ok := cmdVal.(*goja.Object)
	if !ok {
		return nil, errors.New("commands 必须是数组或对象")
	}
	switch cmdsObj.ClassName() {
	case "Array":
		length := int(cmdsObj.Get("length").ToInteger())
		for i := 0; i < length; i++ {
			item := cmdsObj.Get(strconv.Itoa(i))
			itemObj, ok := item.(*goja.Object)
			if !ok || itemObj.ClassName() == "Function" {
				return nil, fmt.Errorf("语音指令 #%d 必须是对象", i+1)
			}
			cmd, err := parseCommandObject(itemObj, i, vm, "")
			if err != nil {
				return nil, err
			}
			out = append(out, cmd)
		}
	case "Object":
		for i, key := range cmdsObj.Keys() {
			item := cmdsObj.Get(key)
			phrase := strings.TrimSpace(key)
			if phrase == "" {
				return nil, fmt.Errorf("commands 对象的第 %d 个指令名称不能为空", i+1)
			}
			if fn, ok := goja.AssertFunction(item); ok {
				cmd, err := newCommand(fn, "", "", fmt.Sprintf("cmd-%d", i+1))
				if err != nil {
					return nil, err
				}
				if err := addExactPhrase(&cmd, phrase); err != nil {
					return nil, fmt.Errorf("语音指令「%s」: %w", phrase, err)
				}
				out = append(out, cmd)
				continue
			}
			itemObj, ok := item.(*goja.Object)
			if !ok {
				return nil, fmt.Errorf("语音指令「%s」必须是函数或包含 handler 的对象", phrase)
			}
			cmd, err := parseCommandObject(itemObj, i, vm, phrase)
			if err != nil {
				return nil, err
			}
			out = append(out, cmd)
		}
	default:
		return nil, errors.New("commands 必须是数组或对象")
	}
	return out, nil
}

func parseCommandObject(obj *goja.Object, index int, vm *goja.Runtime, defaultExact string) (compiledCommand, error) {
	handlerVal := obj.Get("handler")
	fn, ok := goja.AssertFunction(handlerVal)
	if !ok {
		return compiledCommand{}, fmt.Errorf("语音指令 #%d 缺少可调用的 handler 函数", index+1)
	}
	cmd, err := newCommand(
		fn,
		jsStringProp(obj, "id"),
		jsStringProp(obj, "description"),
		fmt.Sprintf("cmd-%d", index+1),
	)
	if err != nil {
		return compiledCommand{}, err
	}
	if v := obj.Get("match"); !isNullish(v) {
		if err := addMatchValue(&cmd, v, vm); err != nil {
			return compiledCommand{}, fmt.Errorf("语音指令 #%d: %w", index+1, err)
		}
	}
	if v := obj.Get("prefix"); !isNullish(v) {
		if err := addPrefixValue(&cmd, v); err != nil {
			return compiledCommand{}, fmt.Errorf("语音指令 #%d: %w", index+1, err)
		}
	}
	if strings.TrimSpace(defaultExact) != "" {
		if err := addExactPhrase(&cmd, defaultExact); err != nil {
			return compiledCommand{}, fmt.Errorf("语音指令 #%d: %w", index+1, err)
		}
	}
	if len(cmd.exact)+len(cmd.prefixes)+len(cmd.regexps) == 0 {
		return compiledCommand{}, fmt.Errorf("语音指令 #%d 缺少 match 或 prefix", index+1)
	}
	cmd.examples = parseCommandExamples(obj)
	return cmd, nil
}

func parseCommandExamples(obj *goja.Object) []string {
	value := obj.Get("examples")
	if isNullish(value) {
		return nil
	}
	if s, ok := value.Export().(string); ok {
		if text := strings.TrimSpace(s); text != "" {
			return []string{text}
		}
		return nil
	}
	arr, ok := value.(*goja.Object)
	if !ok || arr.ClassName() != "Array" {
		return nil
	}
	length := int(arr.Get("length").ToInteger())
	out := make([]string, 0, length)
	for i := 0; i < length && len(out) < 8; i++ {
		item := arr.Get(strconv.Itoa(i))
		if isNullish(item) {
			continue
		}
		if text := strings.TrimSpace(item.String()); text != "" {
			out = append(out, text)
		}
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func newCommand(fn goja.Callable, id, description, defaultID string) (compiledCommand, error) {
	if fn == nil {
		return compiledCommand{}, errors.New("handler 必须是函数")
	}
	id = strings.TrimSpace(id)
	if id == "" {
		id = defaultID
	}
	return compiledCommand{
		ID:          id,
		Description: strings.TrimSpace(description),
		handler:     fn,
	}, nil
}

func addExactPhrase(cmd *compiledCommand, phrase string) error {
	normalized := NormalizeQuery(phrase)
	if normalized == "" {
		return errors.New("匹配口令不能为空")
	}
	cmd.exact = append(cmd.exact, normalized)
	cmd.matchLabels = append(cmd.matchLabels, "匹配："+normalized)
	return nil
}

func addMatchValue(cmd *compiledCommand, value goja.Value, vm *goja.Runtime) error {
	if isNullish(value) {
		return nil
	}
	if obj, ok := value.(*goja.Object); ok {
		switch obj.ClassName() {
		case "Array":
			length := int(obj.Get("length").ToInteger())
			before := len(cmd.exact) + len(cmd.prefixes) + len(cmd.regexps)
			for i := 0; i < length; i++ {
				if err := addMatchValue(cmd, obj.Get(strconv.Itoa(i)), vm); err != nil {
					return err
				}
			}
			if len(cmd.exact)+len(cmd.prefixes)+len(cmd.regexps) == before {
				return errors.New("match 数组不能为空")
			}
			return nil
		case "RegExp":
			return addRegExp(cmd, obj)
		default:
			return errors.New("match 仅支持字符串、正则表达式 /.../ 或它们的数组")
		}
	}
	if _, ok := value.Export().(string); !ok {
		return errors.New("match 仅支持字符串、正则表达式 /.../ 或它们的数组")
	}
	return addExactPhrase(cmd, value.String())
}

func addRegExp(cmd *compiledCommand, obj *goja.Object) error {
	source := jsStringProp(obj, "source")
	flags := jsStringProp(obj, "flags")
	if flags == "" {
		var b strings.Builder
		for _, item := range []struct {
			prop string
			flag byte
		}{
			{"ignoreCase", 'i'},
			{"multiline", 'm'},
			{"dotAll", 's'},
		} {
			if v := obj.Get(item.prop); v != nil && v.ToBoolean() {
				b.WriteByte(item.flag)
			}
		}
		flags = b.String()
	}
	goFlags := ""
	for _, ch := range strings.ToLower(flags) {
		switch ch {
		case 'i', 'm', 's':
			if !strings.ContainsRune(goFlags, ch) {
				goFlags += string(ch)
			}
		case 'g', 'y', 'u', 'd', 'v':
			// JS-only flags that have no effect on Go RE2 matching.
		default:
			return fmt.Errorf("不支持的正则标志 %q", string(ch))
		}
	}
	pattern := source
	if goFlags != "" {
		pattern = "(?" + goFlags + ":" + source + ")"
	}
	re, err := regexp.Compile(pattern)
	if err != nil {
		return fmt.Errorf("正则表达式 /%s/%s 无法编译（仅支持 Go RE2 语法）: %w", source, flags, err)
	}
	cmd.regexps = append(cmd.regexps, re)
	cmd.matchLabels = append(cmd.matchLabels, "正则：/"+source+"/"+flags)
	return nil
}

func addPrefixValue(cmd *compiledCommand, value goja.Value) error {
	if isNullish(value) {
		return nil
	}
	if obj, ok := value.(*goja.Object); ok {
		if obj.ClassName() != "Array" {
			return errors.New("prefix 仅支持字符串或字符串数组")
		}
		length := int(obj.Get("length").ToInteger())
		before := len(cmd.prefixes)
		for i := 0; i < length; i++ {
			if err := addPrefixValue(cmd, obj.Get(strconv.Itoa(i))); err != nil {
				return err
			}
		}
		if len(cmd.prefixes) == before {
			return errors.New("prefix 数组不能为空")
		}
		return nil
	}
	normalized := NormalizeQuery(value.String())
	if normalized == "" {
		return errors.New("prefix 不能为空")
	}
	cmd.prefixes = append(cmd.prefixes, normalized)
	cmd.matchLabels = append(cmd.matchLabels, "前缀："+normalized)
	return nil
}

func runInterruptible(vm *goja.Runtime, ctx context.Context, fn func() (goja.Value, error)) (goja.Value, error) {
	done := make(chan struct{})
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		select {
		case <-ctx.Done():
			vm.Interrupt(ctx.Err())
		case <-done:
		}
	}()
	value, err := fn()
	close(done)
	<-stopped
	vm.ClearInterrupt()
	return value, err
}

func cleanJSError(err error) error {
	if err == nil {
		return nil
	}
	text := strings.TrimSpace(err.Error())
	lines := strings.Split(text, "\n")
	if len(lines) > 3 {
		text = strings.Join(lines[:3], " ")
	}
	if len(text) > 1000 {
		text = text[:1000]
	}
	return errors.New(text)
}

func buildPluginContext(m *Manager, rt *pluginRuntime, ctx context.Context, rawQuery, normalized, arg string, matchArgs []string, device DeviceInfo) *goja.Object {
	vm := rt.vm
	ctxObj := vm.NewObject()
	set := func(name string, value goja.Value) {
		_ = ctxObj.Set(name, value)
	}
	set("rawQuery", vm.ToValue(rawQuery))
	set("query", vm.ToValue(normalized))
	set("arg", vm.ToValue(arg))
	set("device", jsObject(vm, map[string]any{
		"did":       device.DID,
		"device_id": device.DeviceID,
		"name":      device.Name,
		"hardware":  device.Hardware,
	}))
	set("plugin", jsObject(vm, map[string]any{
		"id":   rt.pluginID,
		"name": rt.meta.Name,
	}))
	configValues := m.variablesFor(rt.pluginID)
	for _, variable := range rt.meta.Variables {
		if _, ok := configValues[variable.Key]; !ok {
			configValues[variable.Key] = ""
		}
	}
	configObj := jsValue(vm, configValues)
	set("config", configObj)
	set("variables", configObj)
	set("exec", vm.ToValue(m.execFunc(rt, ctx, false)))
	set("execShell", vm.ToValue(m.execFunc(rt, ctx, true)))

	httpObj := vm.NewObject()
	_ = httpObj.Set("request", vm.ToValue(m.httpRequestFunc(vm, ctx)))
	_ = httpObj.Set("get", vm.ToValue(m.httpGetFunc(vm, ctx)))
	_ = httpObj.Set("post", vm.ToValue(m.httpPostFunc(vm, ctx)))
	set("http", httpObj)

	if svc := m.miHomeService(); svc != nil {
		homeObj := vm.NewObject()
		_ = homeObj.Set("devices", vm.ToValue(mihomeDevicesFunc(vm, ctx, svc)))
		_ = homeObj.Set("spec", vm.ToValue(mihomeSpecFunc(vm, ctx, svc)))
		_ = homeObj.Set("get", vm.ToValue(mihomeGetFunc(vm, ctx, svc)))
		_ = homeObj.Set("set", vm.ToValue(mihomeSetFunc(vm, ctx, svc)))
		_ = homeObj.Set("action", vm.ToValue(mihomeActionFunc(vm, ctx, svc)))
		set("mihome", homeObj)
	}

	logFunc := func(call goja.FunctionCall) goja.Value {
		msg := redact.Text(redact.ReplaceValues(formatJSArgs(call.Arguments), m.variablesFor(rt.pluginID)))
		if len(msg) > 2048 {
			msg = msg[:2048]
		}
		m.logger.Info("语音插件日志", "plugin_id", rt.pluginID, "plugin", rt.meta.Name, "message", msg)
		return goja.Undefined()
	}
	set("log", vm.ToValue(logFunc))
	return ctxObj
}

func executeCommand(m *Manager, rt *pluginRuntime, cmd *compiledCommand, ctx context.Context, rawQuery, normalized, arg string, matchArgs []string, device DeviceInfo) (string, error) {
	vm := rt.vm
	ctxObj := buildPluginContext(m, rt, ctx, rawQuery, normalized, arg, matchArgs, device)

	var matchVal goja.Value = goja.Null()
	if matchArgs != nil {
		matchVal = stringArrayValue(vm, matchArgs)
	}

	handler := cmd.handler
	ret, err := runInterruptible(vm, ctx, func() (goja.Value, error) {
		return handler(goja.Undefined(), ctxObj, matchVal)
	})
	if err != nil {
		if ctx.Err() != nil {
			return "", fmt.Errorf("执行超时或已取消: %w", ctx.Err())
		}
		return "", cleanJSError(err)
	}
	ret, err = resolveHandlerReturn(vm, ret)
	if err != nil {
		return "", err
	}
	return handlerResultText(rt.meta.Name, ret), nil
}

func matchDynamicQuery(m *Manager, rt *pluginRuntime, matcher goja.Callable, ctx context.Context, rawQuery, normalized string, device DeviceInfo) (string, string, []string, bool, error) {
	vm := rt.vm
	ctxObj := buildPluginContext(m, rt, ctx, rawQuery, normalized, "", nil, device)
	ret, err := runInterruptible(vm, ctx, func() (goja.Value, error) {
		return matcher(goja.Undefined(), ctxObj, vm.ToValue(normalized))
	})
	if err != nil {
		if ctx.Err() != nil {
			return "", "", nil, false, fmt.Errorf("匹配超时或已取消: %w", ctx.Err())
		}
		return "", "", nil, false, cleanJSError(err)
	}
	ret, err = resolveHandlerReturn(vm, ret)
	if err != nil {
		return "", "", nil, false, err
	}
	if isNullish(ret) {
		return "", "", nil, false, nil
	}
	if id, ok := ret.Export().(string); ok {
		id = strings.TrimSpace(id)
		if id == "" {
			return "", "", nil, false, nil
		}
		return id, "", nil, true, nil
	}
	obj, ok := ret.(*goja.Object)
	if !ok || obj.ClassName() != "Object" {
		return "", "", nil, false, errors.New("matchQuery 必须返回 null 或 {id, arg?, match?}")
	}
	id := jsStringProp(obj, "id")
	if id == "" {
		return "", "", nil, false, errors.New("matchQuery 返回对象缺少 id")
	}
	arg := ""
	if av := obj.Get("arg"); !isNullish(av) {
		if s, ok := av.Export().(string); ok {
			arg = s
		} else {
			arg = av.String()
		}
	}
	var matchArgs []string
	if mv := obj.Get("match"); !isNullish(mv) {
		if arr, ok := mv.(*goja.Object); ok && arr.ClassName() == "Array" {
			length := int(arr.Get("length").ToInteger())
			matchArgs = make([]string, 0, length)
			for i := 0; i < length; i++ {
				item := arr.Get(strconv.Itoa(i))
				if isNullish(item) {
					matchArgs = append(matchArgs, "")
				} else {
					matchArgs = append(matchArgs, item.String())
				}
			}
		}
	}
	return id, arg, matchArgs, true, nil
}

func executeConfigAction(m *Manager, rt *pluginRuntime, action string, ctx context.Context, params map[string]any) (any, error) {
	fn := rt.configActions[action]
	if fn == nil {
		return nil, ErrConfigActionNotFound
	}
	vm := rt.vm
	ctxObj := buildPluginContext(m, rt, ctx, "", "", "", nil, DeviceInfo{})
	var paramsVal goja.Value
	if params == nil {
		paramsVal = vm.NewObject()
	} else {
		paramsVal = jsValue(vm, params)
	}
	ret, err := runInterruptible(vm, ctx, func() (goja.Value, error) {
		return fn(goja.Undefined(), ctxObj, paramsVal)
	})
	if err != nil {
		if ctx.Err() != nil {
			return nil, fmt.Errorf("配置操作超时或已取消: %w", ctx.Err())
		}
		return nil, cleanJSError(err)
	}
	ret, err = resolveHandlerReturn(vm, ret)
	if err != nil {
		return nil, err
	}
	if isNullish(ret) {
		return nil, nil
	}
	exported := ret.Export()
	if exported == nil {
		return nil, nil
	}
	data, err := json.Marshal(exported)
	if err != nil {
		return nil, fmt.Errorf("配置操作返回结果无法序列化: %w", err)
	}
	var out any
	if err := json.Unmarshal(data, &out); err != nil {
		return nil, fmt.Errorf("配置操作返回结果格式无效: %w", err)
	}
	return out, nil
}

func resolveHandlerReturn(vm *goja.Runtime, ret goja.Value) (goja.Value, error) {
	obj, ok := ret.(*goja.Object)
	if !ok {
		return ret, nil
	}
	promise, ok := obj.Export().(*goja.Promise)
	if !ok {
		return ret, nil
	}
	if promise.State() == goja.PromiseStatePending {
		// Drain already-resolved microtasks; all ctx helpers are synchronous.
		_, _ = vm.RunString("void 0")
	}
	switch promise.State() {
	case goja.PromiseStateFulfilled:
		return promise.Result(), nil
	case goja.PromiseStateRejected:
		reason := promise.Result()
		message := "异步执行被拒绝"
		if !isNullish(reason) {
			if reasonObj, ok := reason.(*goja.Object); ok {
				if msgVal := reasonObj.Get("message"); !isNullish(msgVal) {
					message = msgVal.String()
				} else {
					message = valueText(reason)
				}
			} else {
				message = reason.String()
			}
		}
		return nil, errors.New(message)
	default:
		return nil, errors.New("异步操作未完成，请使用 ctx 的同步辅助函数")
	}
}

func handlerResultText(pluginName string, ret goja.Value) string {
	if isNullish(ret) {
		return fmt.Sprintf("语音插件「%s」已执行", pluginName)
	}
	if obj, ok := ret.(*goja.Object); ok {
		if msgVal := obj.Get("message"); !isNullish(msgVal) {
			if s, ok := msgVal.Export().(string); ok && strings.TrimSpace(s) != "" {
				return s
			}
		}
	}
	if s, ok := ret.Export().(string); ok {
		return s
	}
	raw := ret.Export()
	if raw != nil {
		if data, err := json.Marshal(raw); err == nil {
			text := string(data)
			if text != "" && text != "null" {
				return text
			}
		}
	}
	return ret.String()
}

func valueText(v goja.Value) string {
	if isNullish(v) {
		return ""
	}
	if s, ok := v.Export().(string); ok {
		return s
	}
	if data, err := json.Marshal(v.Export()); err == nil {
		return string(data)
	}
	return v.String()
}

func formatJSArgs(args []goja.Value) string {
	parts := make([]string, 0, len(args))
	for _, arg := range args {
		if arg == nil || goja.IsUndefined(arg) {
			parts = append(parts, "undefined")
			continue
		}
		if goja.IsNull(arg) {
			parts = append(parts, "null")
			continue
		}
		if s, ok := arg.Export().(string); ok {
			parts = append(parts, s)
			continue
		}
		parts = append(parts, valueText(arg))
	}
	return strings.Join(parts, " ")
}

func jsStringProp(obj *goja.Object, name string) string {
	if obj == nil {
		return ""
	}
	value := obj.Get(name)
	if isNullish(value) {
		return ""
	}
	if s, ok := value.Export().(string); ok {
		return strings.TrimSpace(s)
	}
	return ""
}

func jsIntProp(obj *goja.Object, name string) (int64, bool) {
	if obj == nil {
		return 0, false
	}
	value := obj.Get(name)
	if isNullish(value) {
		return 0, false
	}
	switch v := value.Export().(type) {
	case int64:
		return v, true
	case float64:
		return int64(v), true
	case int:
		return int64(v), true
	case string:
		parsed, err := strconv.ParseInt(strings.TrimSpace(v), 10, 64)
		return parsed, err == nil
	}
	return value.ToInteger(), true
}

func isNullish(value goja.Value) bool {
	return value == nil || goja.IsUndefined(value) || goja.IsNull(value)
}

func firstNonEmpty(values ...string) string {
	for _, value := range values {
		if trimmed := strings.TrimSpace(value); trimmed != "" {
			return trimmed
		}
	}
	return ""
}

func clampDuration(value, minValue, maxValue time.Duration) time.Duration {
	if value < minValue {
		return minValue
	}
	if value > maxValue {
		return maxValue
	}
	return value
}

func jsObject(vm *goja.Runtime, fields map[string]any) *goja.Object {
	obj := vm.NewObject()
	for key, value := range fields {
		_ = obj.Set(key, jsValue(vm, value))
	}
	return obj
}

func jsValue(vm *goja.Runtime, value any) goja.Value {
	switch typed := value.(type) {
	case nil:
		return goja.Null()
	case goja.Value:
		return typed
	case map[string]any:
		return jsObject(vm, typed)
	case map[string]string:
		converted := make(map[string]any, len(typed))
		for k, v := range typed {
			converted[k] = v
		}
		return jsObject(vm, converted)
	case []string:
		return stringArrayValue(vm, typed)
	case []any:
		arr := vm.NewArray()
		for i, item := range typed {
			_ = arr.Set(strconv.Itoa(i), jsValue(vm, item))
		}
		_ = arr.Set("length", len(typed))
		return arr
	default:
		return vm.ToValue(value)
	}
}

func stringArrayValue(vm *goja.Runtime, values []string) *goja.Object {
	arr := vm.NewArray()
	for i, value := range values {
		_ = arr.Set(strconv.Itoa(i), vm.ToValue(value))
	}
	_ = arr.Set("length", len(values))
	return arr
}

type limitedBuffer struct {
	buf   bytes.Buffer
	limit int
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	original := len(p)
	if b.buf.Len() < b.limit {
		remaining := b.limit - b.buf.Len()
		if len(p) > remaining {
			p = p[:remaining]
		}
		_, _ = b.buf.Write(p)
	}
	return original, nil
}

func (b *limitedBuffer) String() string { return b.buf.String() }

type processResult struct {
	exitCode int
	stdout   string
	stderr   string
}

func (m *Manager) execFunc(rt *pluginRuntime, runCtx context.Context, shell bool) func(goja.FunctionCall) goja.Value {
	vm := rt.vm
	return func(call goja.FunctionCall) goja.Value {
		if runCtx.Err() != nil {
			panic(vm.NewGoError(fmt.Errorf("外部命令执行已取消: %w", runCtx.Err())))
		}
		var (
			program string
			command string
			args    []string
			opts    map[string]any
			err     error
		)
		if shell {
			command = strings.TrimSpace(call.Argument(0).String())
			if command == "" {
				panic(vm.NewGoError(errors.New("execShell 缺少要执行的命令字符串")))
			}
			opts, err = parseOptionsArg(call.Argument(1))
		} else {
			program = strings.TrimSpace(call.Argument(0).String())
			if program == "" {
				panic(vm.NewGoError(errors.New("exec 缺少要执行的程序名")))
			}
			args, err = parseStringArrayArg(call.Argument(1))
			if err == nil {
				opts, err = parseOptionsArg(call.Argument(2))
			}
		}
		if err != nil {
			panic(vm.NewGoError(err))
		}
		res, err := m.runProcess(runCtx, shell, program, command, args, opts)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsObject(vm, map[string]any{
			"exitCode": res.exitCode,
			"stdout":   res.stdout,
			"stderr":   res.stderr,
		})
	}
}

func parseOptionsArg(value goja.Value) (map[string]any, error) {
	if isNullish(value) {
		return map[string]any{}, nil
	}
	exported := value.Export()
	opts, ok := exported.(map[string]any)
	if !ok {
		return nil, errors.New("options 必须是对象")
	}
	return opts, nil
}

func parseStringArrayArg(value goja.Value) ([]string, error) {
	if isNullish(value) {
		return nil, nil
	}
	obj, ok := value.(*goja.Object)
	if !ok || obj.ClassName() != "Array" {
		return nil, errors.New("args 必须是字符串数组")
	}
	length := int(obj.Get("length").ToInteger())
	out := make([]string, 0, length)
	for i := 0; i < length; i++ {
		item := obj.Get(strconv.Itoa(i))
		if isNullish(item) {
			return nil, fmt.Errorf("args[%d] 不能为空", i)
		}
		if _, exportedString := item.Export().(string); !exportedString {
			return nil, fmt.Errorf("args[%d] 必须是字符串", i)
		}
		out = append(out, item.String())
	}
	return out, nil
}

func jsStringArgument(call goja.FunctionCall, index int) string {
	if index < 0 || index >= len(call.Arguments) {
		return ""
	}
	value := call.Argument(index)
	if isNullish(value) {
		return ""
	}
	return strings.TrimSpace(value.String())
}

func jsIntValue(value goja.Value) (int, bool) {
	if isNullish(value) {
		return 0, false
	}
	switch v := value.Export().(type) {
	case int64:
		return int(v), true
	case int:
		return v, true
	case float64:
		return int(v), true
	case string:
		parsed, err := strconv.Atoi(strings.TrimSpace(v))
		return parsed, err == nil
	}
	return int(value.ToInteger()), true
}

func parseMiHomePropsArg(value goja.Value, requireValue bool) ([]mihome.Prop, error) {
	if isNullish(value) {
		return nil, errors.New("属性列表不能为空")
	}
	arr, ok := value.(*goja.Object)
	if !ok || arr.ClassName() != "Array" {
		return nil, errors.New("属性列表必须是数组，例如 [{siid:2,piid:1}]")
	}
	length := int(arr.Get("length").ToInteger())
	if length <= 0 {
		return nil, errors.New("属性列表不能为空")
	}
	if length > 1000 {
		return nil, errors.New("一次最多操作 1000 个属性")
	}
	out := make([]mihome.Prop, 0, length)
	for i := 0; i < length; i++ {
		itemVal := arr.Get(strconv.Itoa(i))
		item, ok := itemVal.(*goja.Object)
		if !ok || item.ClassName() == "Array" || item.ClassName() == "Function" {
			return nil, fmt.Errorf("属性 #%d 必须是对象", i+1)
		}
		siid, ok := jsIntProp(item, "siid")
		if !ok || siid <= 0 {
			return nil, fmt.Errorf("属性 #%d 缺少有效的 siid", i+1)
		}
		piid, ok := jsIntProp(item, "piid")
		if !ok || piid <= 0 {
			return nil, fmt.Errorf("属性 #%d 缺少有效的 piid", i+1)
		}
		prop := mihome.Prop{SIID: int(siid), PIID: int(piid)}
		if valueVal := item.Get("value"); !isNullish(valueVal) {
			prop.Value = valueVal.Export()
		} else if requireValue {
			return nil, fmt.Errorf("属性 #%d 缺少 value", i+1)
		}
		out = append(out, prop)
	}
	return out, nil
}

func parseMiHomeActionArgs(value goja.Value) ([]any, error) {
	if isNullish(value) {
		return []any{}, nil
	}
	arr, ok := value.(*goja.Object)
	if !ok || arr.ClassName() != "Array" {
		return nil, errors.New("动作参数必须是数组")
	}
	length := int(arr.Get("length").ToInteger())
	if length > 100 {
		return nil, errors.New("动作参数过多")
	}
	out := make([]any, 0, length)
	for i := 0; i < length; i++ {
		item := arr.Get(strconv.Itoa(i))
		if isNullish(item) {
			out = append(out, nil)
			continue
		}
		out = append(out, item.Export())
	}
	return out, nil
}

// jsJSONValue converts arbitrary Go data (structs, slices, maps) into plain
// JavaScript values by going through encoding/json.
func jsJSONValue(vm *goja.Runtime, value any) goja.Value {
	data, err := json.Marshal(value)
	if err != nil {
		return vm.ToValue(value)
	}
	var generic any
	if err := json.Unmarshal(data, &generic); err != nil {
		return vm.ToValue(value)
	}
	return jsValue(vm, generic)
}

func mihomeDevicesFunc(vm *goja.Runtime, runCtx context.Context, svc mihome.Service) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		devices, err := svc.ListDevices(runCtx)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsJSONValue(vm, devices)
	}
}

func mihomeSpecFunc(vm *goja.Runtime, runCtx context.Context, svc mihome.Service) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		model := jsStringArgument(call, 0)
		if model == "" {
			panic(vm.NewGoError(errors.New("ctx.mihome.spec 缺少设备型号 model")))
		}
		spec, err := svc.Spec(runCtx, model)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsJSONValue(vm, spec)
	}
}

func mihomeGetFunc(vm *goja.Runtime, runCtx context.Context, svc mihome.Service) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		did := jsStringArgument(call, 0)
		if did == "" {
			panic(vm.NewGoError(errors.New("ctx.mihome.get 缺少设备 DID")))
		}
		props, err := parseMiHomePropsArg(call.Argument(1), false)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		results, err := svc.GetProps(runCtx, did, props)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsJSONValue(vm, results)
	}
}

func mihomeSetFunc(vm *goja.Runtime, runCtx context.Context, svc mihome.Service) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		did := jsStringArgument(call, 0)
		if did == "" {
			panic(vm.NewGoError(errors.New("ctx.mihome.set 缺少设备 DID")))
		}
		props, err := parseMiHomePropsArg(call.Argument(1), true)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		results, err := svc.SetProps(runCtx, did, props)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsJSONValue(vm, results)
	}
}

func mihomeActionFunc(vm *goja.Runtime, runCtx context.Context, svc mihome.Service) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		did := jsStringArgument(call, 0)
		if did == "" {
			panic(vm.NewGoError(errors.New("ctx.mihome.action 缺少设备 DID")))
		}
		siid, ok := jsIntValue(call.Argument(1))
		if !ok || siid <= 0 {
			panic(vm.NewGoError(errors.New("ctx.mihome.action 缺少有效的 siid")))
		}
		aiid, ok := jsIntValue(call.Argument(2))
		if !ok || aiid <= 0 {
			panic(vm.NewGoError(errors.New("ctx.mihome.action 缺少有效的 aiid")))
		}
		args, err := parseMiHomeActionArgs(call.Argument(3))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		if err := svc.Action(runCtx, did, siid, aiid, args); err != nil {
			panic(vm.NewGoError(err))
		}
		return goja.Undefined()
	}
}

func optionInt(opts map[string]any, key string, defaultValue, maxValue int64) (int64, error) {
	value, ok := opts[key]
	if !ok || value == nil {
		return defaultValue, nil
	}
	var parsed int64
	switch v := value.(type) {
	case int64:
		parsed = v
	case float64:
		parsed = int64(v)
	case int:
		parsed = int64(v)
	case string:
		n, err := strconv.ParseInt(strings.TrimSpace(v), 10, 64)
		if err != nil {
			return 0, fmt.Errorf("%s 必须是整数", key)
		}
		parsed = n
	default:
		return 0, fmt.Errorf("%s 必须是整数", key)
	}
	if parsed <= 0 {
		return defaultValue, nil
	}
	if maxValue > 0 && parsed > maxValue {
		parsed = maxValue
	}
	return parsed, nil
}

func optionString(opts map[string]any, key string) string {
	value, ok := opts[key]
	if !ok || value == nil {
		return ""
	}
	if s, ok := value.(string); ok {
		return strings.TrimSpace(s)
	}
	return strings.TrimSpace(fmt.Sprint(value))
}

func optionStringMap(opts map[string]any, key string) map[string]string {
	value, ok := opts[key]
	if !ok || value == nil {
		return nil
	}
	out := make(map[string]string)
	switch typed := value.(type) {
	case map[string]any:
		for k, v := range typed {
			if v != nil {
				out[strings.TrimSpace(k)] = strings.TrimSpace(fmt.Sprint(v))
			}
		}
	case map[string]string:
		for k, v := range typed {
			out[strings.TrimSpace(k)] = strings.TrimSpace(v)
		}
	}
	return out
}

func (m *Manager) runProcess(runCtx context.Context, shell bool, program, command string, args []string, opts map[string]any) (processResult, error) {
	timeoutMS, err := optionInt(opts, "timeoutMs", int64(defaultHelperTimeout/time.Millisecond), int64(maxInputTimeout/time.Millisecond))
	if err != nil {
		return processResult{}, err
	}
	ctx, cancel := context.WithTimeout(runCtx, time.Duration(timeoutMS)*time.Millisecond)
	defer cancel()

	var cmd *exec.Cmd
	if shell {
		if runtime.GOOS == "windows" {
			shellPath := os.Getenv("ComSpec")
			if shellPath == "" {
				shellPath = "cmd.exe"
			}
			cmd = exec.CommandContext(ctx, shellPath, "/C", command)
		} else {
			cmd = exec.CommandContext(ctx, "sh", "-c", command)
		}
	} else {
		cmd = exec.CommandContext(ctx, program, args...)
	}
	if cwd := optionString(opts, "cwd"); cwd != "" {
		cmd.Dir = cwd
	}
	if envAdd := optionStringMap(opts, "env"); len(envAdd) > 0 {
		env := os.Environ()
		for key, value := range envAdd {
			env = append(env, key+"="+value)
		}
		cmd.Env = env
	}
	stdout := &limitedBuffer{limit: maxOutputBytes}
	stderr := &limitedBuffer{limit: maxOutputBytes}
	cmd.Stdout = stdout
	cmd.Stderr = stderr
	err = cmd.Run()
	if err != nil {
		if ctx.Err() != nil {
			return processResult{}, fmt.Errorf("执行外部命令超时或已取消: %w", ctx.Err())
		}
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) {
			return processResult{exitCode: exitErr.ExitCode(), stdout: stdout.String(), stderr: stderr.String()}, nil
		}
		return processResult{}, fmt.Errorf("执行外部命令失败: %w", err)
	}
	return processResult{exitCode: 0, stdout: stdout.String(), stderr: stderr.String()}, nil
}

func (m *Manager) httpRequestFunc(vm *goja.Runtime, runCtx context.Context) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		opts, err := parseOptionsArg(call.Argument(0))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		result, err := m.doHTTP(runCtx, opts)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsObject(vm, result)
	}
}

func (m *Manager) httpGetFunc(vm *goja.Runtime, runCtx context.Context) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		rawURL := strings.TrimSpace(call.Argument(0).String())
		if rawURL == "" {
			panic(vm.NewGoError(errors.New("http.get 缺少 url")))
		}
		opts, err := parseOptionsArg(call.Argument(1))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		opts["url"] = rawURL
		opts["method"] = http.MethodGet
		result, err := m.doHTTP(runCtx, opts)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsObject(vm, result)
	}
}

func (m *Manager) httpPostFunc(vm *goja.Runtime, runCtx context.Context) func(goja.FunctionCall) goja.Value {
	return func(call goja.FunctionCall) goja.Value {
		rawURL := strings.TrimSpace(call.Argument(0).String())
		if rawURL == "" {
			panic(vm.NewGoError(errors.New("http.post 缺少 url")))
		}
		bodyArg := call.Argument(1)
		opts, err := parseOptionsArg(call.Argument(2))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		opts["url"] = rawURL
		opts["method"] = http.MethodPost
		if !isNullish(bodyArg) {
			if _, exists := opts["json"]; !exists {
				if _, existsBody := opts["body"]; !existsBody {
					opts["body"] = bodyArg.Export()
				}
			}
		}
		result, err := m.doHTTP(runCtx, opts)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return jsObject(vm, result)
	}
}

// doHTTP executes ctx.http requests with explicit timeouts and response caps.
func (m *Manager) doHTTP(runCtx context.Context, opts map[string]any) (map[string]any, error) {
	rawURL := optionString(opts, "url")
	if rawURL == "" {
		return nil, errors.New("http.request 缺少 url")
	}
	method := strings.ToUpper(optionString(opts, "method"))
	if method == "" {
		method = http.MethodGet
	}
	timeoutMS, err := optionInt(opts, "timeoutMs", int64(defaultHelperTimeout/time.Millisecond), int64(maxInputTimeout/time.Millisecond))
	if err != nil {
		return nil, err
	}
	maxBytes, err := optionInt(opts, "maxBytes", maxHTTPResponseBytes, maxHTTPResponseBytes)
	if err != nil {
		return nil, err
	}
	if maxBytes < 1 {
		maxBytes = maxHTTPResponseBytes
	}

	var body io.Reader
	headers := optionStringMap(opts, "headers")
	if headers == nil {
		headers = make(map[string]string)
	}
	if jsonValue, ok := opts["json"]; ok && jsonValue != nil {
		data, err := json.Marshal(jsonValue)
		if err != nil {
			return nil, fmt.Errorf("序列化 json 请求体失败: %w", err)
		}
		body = bytes.NewReader(data)
		if !hasHeaderFold(headers, "Content-Type") {
			headers["Content-Type"] = "application/json"
		}
	} else if rawBody, ok := opts["body"]; ok && rawBody != nil {
		if text, ok := rawBody.(string); ok {
			body = strings.NewReader(text)
		} else {
			data, err := json.Marshal(rawBody)
			if err != nil {
				return nil, fmt.Errorf("序列化请求体失败: %w", err)
			}
			body = bytes.NewReader(data)
			if !hasHeaderFold(headers, "Content-Type") {
				headers["Content-Type"] = "application/json"
			}
		}
	}

	ctx, cancel := context.WithTimeout(runCtx, time.Duration(timeoutMS)*time.Millisecond)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, method, rawURL, body)
	if err != nil {
		return nil, fmt.Errorf("创建 HTTP 请求失败: %w", err)
	}
	for key, value := range headers {
		if key != "" {
			req.Header.Set(key, value)
		}
	}
	if req.Header.Get("User-Agent") == "" {
		req.Header.Set("User-Agent", "MiniHomeMusic-VoicePlugin")
	}
	resp, err := m.httpClient().Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, fmt.Errorf("HTTP 请求超时或已取消: %w", ctx.Err())
		}
		return nil, fmt.Errorf("HTTP 请求失败: %w", err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		return nil, fmt.Errorf("读取 HTTP 响应失败: %w", err)
	}
	if int64(len(data)) > maxBytes {
		return nil, fmt.Errorf("HTTP 响应超过大小限制（最多 %d 字节）", maxBytes)
	}
	respHeaders := make(map[string]string, len(resp.Header))
	for key, values := range resp.Header {
		respHeaders[key] = strings.Join(values, ", ")
	}
	return map[string]any{
		"status":  resp.StatusCode,
		"ok":      resp.StatusCode >= 200 && resp.StatusCode < 300,
		"headers": respHeaders,
		"body":    string(data),
	}, nil
}

func hasHeaderFold(headers map[string]string, key string) bool {
	for existing := range headers {
		if strings.EqualFold(existing, key) {
			return true
		}
	}
	return false
}
