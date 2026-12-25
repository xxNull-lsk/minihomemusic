package plugins

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/andybalholm/cascadia"
	"github.com/dop251/goja"
	"golang.org/x/net/html"

	"minihomemusic/internal/redact"
)

type compiledMeta struct {
	Platform             string
	Version              string
	Author               string
	Description          string
	Methods              []string
	SupportedSearchTypes []string
	Variables            []UserVariable
}

var pluginMethodNames = []string{
	"search",
	"getMediaSource",
	"getMusicInfo",
	"getLyric",
	"getAlbumInfo",
	"getArtistWorks",
	"getMusicSheetInfo",
	"getPlaylistInfo",
	"getTopLists",
	"getTopListDetail",
	"getRecommendSheetTags",
	"getRecommendPlaylistTags",
	"getRecommendSheetsByTag",
	"getRecommendPlaylistsByTag",
	"importMusicItem",
	"importMusicSheet",
	"importPlaylist",
}

var deprecatedPluginMethods = map[string]string{
	"getPlaylistInfo":            "getMusicSheetInfo",
	"getRecommendPlaylistTags":   "getRecommendSheetTags",
	"getRecommendPlaylistsByTag": "getRecommendSheetsByTag",
	"importPlaylist":             "importMusicSheet",
}

// Runner executes one plugin script in an isolated goja VM.
type Runner struct {
	host     *Manager
	pluginID string

	mu         sync.Mutex
	vm         *goja.Runtime
	definition *goja.Object
	meta       compiledMeta
	loading    bool
	callCtx    context.Context

	htmlNodes     map[int]*html.Node
	htmlIDs       map[*html.Node]int
	htmlNextID    int
	selectorCache map[string]cascadia.Selector
}

var sourceMapComment = regexp.MustCompile(`(?m)^\s*//#\s*sourceMappingURL=.*$`)

func newRunner(host *Manager, pluginID, source string) (*Runner, error) {
	// The top-level test snippets sometimes present in bundled plugins should not
	// perform real network requests while the plugin is being loaded.
	source = sourceMapComment.ReplaceAllString(source, "")
	r := &Runner{host: host, pluginID: pluginID}
	vm := goja.New()
	r.vm = vm
	r.callCtx = context.Background()
	r.registerNativeHelpers()
	if _, err := vm.RunString(modulesPrelude); err != nil {
		return nil, fmt.Errorf("初始化插件环境失败: %w", err)
	}
	wrapped := "(function(require, __musicfree_require, module, exports, console, env, URL, process) {\n" + source + "\n})"
	value, err := vm.RunString(wrapped)
	if err != nil {
		return nil, fmt.Errorf("解析插件脚本失败: %w", err)
	}
	factory, ok := goja.AssertFunction(value)
	if !ok {
		return nil, errors.New("插件脚本格式无效")
	}
	moduleObj := vm.NewObject()
	exportsObj := vm.NewObject()
	if err := moduleObj.Set("exports", exportsObj); err != nil {
		return nil, err
	}
	requireVal := vm.Get("__mf_require")
	consoleVal := vm.Get("__mf_console")
	envVal := vm.Get("__mf_env")
	urlVal := vm.Get("__mf_URL")
	processVal := vm.Get("__mf_process")
	if requireVal == nil || consoleVal == nil || envVal == nil || urlVal == nil || processVal == nil {
		return nil, errors.New("插件运行环境初始化不完整")
	}
	loadCtx, cancelLoad := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancelLoad()
	r.loading = true
	_, err = r.runInterruptible(loadCtx, func() (goja.Value, error) {
		return factory(goja.Undefined(), requireVal, requireVal, moduleObj, exportsObj, consoleVal, envVal, urlVal, processVal)
	})
	r.loading = false
	if err != nil {
		return nil, fmt.Errorf("执行插件脚本失败: %w", err)
	}
	exported := moduleObj.Get("exports")
	if exported == nil || goja.IsUndefined(exported) || goja.IsNull(exported) {
		return nil, errors.New("插件未导出内容")
	}
	defVal := exported
	if obj, ok := exported.(*goja.Object); ok {
		if defaultVal := obj.Get("default"); defaultVal != nil && !goja.IsUndefined(defaultVal) && !goja.IsNull(defaultVal) {
			defVal = defaultVal
		}
	}
	defObj, ok := defVal.(*goja.Object)
	if !ok {
		return nil, errors.New("插件导出对象无效")
	}
	meta := extractPluginMeta(defObj)
	if meta.Platform == "" {
		return nil, errors.New("插件缺少 platform 字段")
	}
	r.definition = defObj
	r.meta = meta
	return r, nil
}

func compilePluginMeta(host *Manager, pluginID, source string) (compiledMeta, error) {
	runner, err := newRunner(host, pluginID, source)
	if err != nil {
		return compiledMeta{}, err
	}
	return runner.meta, nil
}

func (r *Runner) Meta() compiledMeta {
	return r.meta
}

func extractPluginMeta(def *goja.Object) compiledMeta {
	meta := compiledMeta{
		Platform:    jsStringProp(def, "platform"),
		Version:     jsStringProp(def, "version"),
		Author:      firstNonEmptyLocal(jsStringProp(def, "author"), jsStringProp(def, "name")),
		Description: jsStringProp(def, "description"),
	}
	seenMethods := map[string]struct{}{}
	for _, name := range pluginMethodNames {
		if isPluginMethod(def, name) {
			if _, ok := seenMethods[name]; !ok {
				meta.Methods = append(meta.Methods, name)
				seenMethods[name] = struct{}{}
			}
		}
	}
	if meta.Methods == nil {
		meta.Methods = []string{}
	}
	if raw := def.Get("supportedSearchType"); raw != nil {
		meta.SupportedSearchTypes = appendUniqueStrings(meta.SupportedSearchTypes, jsStringList(raw)...)
	}
	if raw := def.Get("supportedSearchTypes"); raw != nil {
		meta.SupportedSearchTypes = appendUniqueStrings(meta.SupportedSearchTypes, jsStringList(raw)...)
	}
	if raw := def.Get("userVariables"); raw != nil && !goja.IsUndefined(raw) && !goja.IsNull(raw) {
		var decoded []map[string]any
		if value := exportToAny(raw); value != nil {
			data, _ := json.Marshal(value)
			_ = json.Unmarshal(data, &decoded)
		}
		for _, item := range decoded {
			key := strings.TrimSpace(stringValue(item["key"]))
			if key == "" {
				continue
			}
			meta.Variables = append(meta.Variables, UserVariable{
				Key:  key,
				Name: firstNonEmptyLocal(stringValue(item["name"]), key),
				Hint: stringValue(item["hint"]),
				Type: stringValue(item["type"]),
			})
		}
	}
	if meta.Description == "" {
		meta.Description = jsStringProp(def, "description")
	}
	return meta
}

func appendUniqueStrings(base []string, values ...string) []string {
	seen := make(map[string]struct{}, len(base))
	for _, item := range base {
		seen[item] = struct{}{}
	}
	for _, value := range values {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		base = append(base, value)
	}
	return base
}

func jsStringProp(obj *goja.Object, name string) string {
	if obj == nil {
		return ""
	}
	value := obj.Get(name)
	if value == nil || goja.IsUndefined(value) || goja.IsNull(value) {
		return ""
	}
	if s, ok := value.Export().(string); ok {
		return strings.TrimSpace(s)
	}
	return ""
}

func jsStringList(value goja.Value) []string {
	if value == nil || goja.IsUndefined(value) || goja.IsNull(value) {
		return nil
	}
	exported := exportToAny(value)
	items, ok := exported.([]any)
	if !ok {
		return nil
	}
	out := make([]string, 0, len(items))
	for _, item := range items {
		if s := stringValue(item); s != "" {
			out = append(out, s)
		}
	}
	return out
}

func exportToAny(value goja.Value) any {
	if value == nil || goja.IsUndefined(value) || goja.IsNull(value) {
		return nil
	}
	raw := value.Export()
	data, err := json.Marshal(raw)
	if err != nil {
		return nil
	}
	var out any
	if err := json.Unmarshal(data, &out); err != nil {
		return nil
	}
	return out
}

func isPluginMethod(def *goja.Object, name string) bool {
	if def == nil {
		return false
	}
	value := def.Get(name)
	if _, ok := goja.AssertFunction(value); ok {
		return true
	}
	if alt := deprecatedPluginMethods[name]; alt != "" {
		value = def.Get(alt)
		_, ok := goja.AssertFunction(value)
		return ok
	}
	return false
}

func (r *Runner) resolveMethod(name string) goja.Value {
	if r.definition == nil {
		return nil
	}
	value := r.definition.Get(name)
	if _, ok := goja.AssertFunction(value); ok {
		return value
	}
	if alt := deprecatedPluginMethods[name]; alt != "" {
		value = r.definition.Get(alt)
		if _, ok := goja.AssertFunction(value); ok {
			return value
		}
	}
	return nil
}

func jsonToJS(vm *goja.Runtime, value any) (goja.Value, error) {
	if value == nil {
		return goja.Null(), nil
	}
	data, err := json.Marshal(value)
	if err != nil {
		return nil, err
	}
	v, err := vm.RunString("(" + string(data) + ")")
	if err != nil {
		return nil, err
	}
	return v, nil
}

func promiseResult(p *goja.Promise) (any, error) {
	if p == nil {
		return nil, nil
	}
	switch p.State() {
	case goja.PromiseStateFulfilled:
		return p.Result().Export(), nil
	case goja.PromiseStateRejected:
		reason := p.Result()
		if reason == nil || goja.IsUndefined(reason) || goja.IsNull(reason) {
			return nil, errors.New("Promise rejected")
		}
		if obj, ok := reason.(*goja.Object); ok {
			if msg := obj.Get("message"); msg != nil && !goja.IsUndefined(msg) && !goja.IsNull(msg) {
				return nil, errors.New(msg.String())
			}
		}
		return nil, errors.New(reason.String())
	default:
		return nil, errors.New("Promise 未完成")
	}
}

// Call invokes a plugin method and waits for its result. goja drains promise
// jobs when leaving the runtime, so synchronous HTTP shims inside async methods
// settle before Call returns.
func (r *Runner) Call(ctx context.Context, method string, args ...any) (any, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	value := r.resolveMethod(method)
	if value == nil {
		return nil, nil
	}
	fn, ok := goja.AssertFunction(value)
	if !ok {
		return nil, fmt.Errorf("插件方法 %s 不可调用", method)
	}
	jsArgs := make([]goja.Value, 0, len(args))
	for _, arg := range args {
		jsArg, err := jsonToJS(r.vm, arg)
		if err != nil {
			return nil, err
		}
		jsArgs = append(jsArgs, jsArg)
	}
	r.callCtx = ctx
	defer func() { r.callCtx = context.Background() }()
	ret, err := r.runInterruptible(ctx, func() (goja.Value, error) {
		return fn(r.definition, jsArgs...)
	})
	if err != nil {
		if ctx.Err() != nil {
			return nil, fmt.Errorf("插件执行超时或已取消: %w", ctx.Err())
		}
		return nil, r.sanitizeError(cleanJSError(err))
	}
	if obj, ok := ret.(*goja.Object); ok {
		if p, ok := obj.Export().(*goja.Promise); ok {
			if p.State() == goja.PromiseStatePending {
				// Give queued microtasks a chance to run (for example when a
				// plugin wraps a call in an extra Promise chain).
				_, _ = r.vm.RunString("void 0")
			}
			result, promiseErr := promiseResult(p)
			if promiseErr != nil {
				return nil, r.sanitizeError(promiseErr)
			}
			if result == nil {
				return nil, nil
			}
			data, err := json.Marshal(result)
			if err != nil {
				return nil, err
			}
			var out any
			if err := json.Unmarshal(data, &out); err != nil {
				return nil, err
			}
			return out, nil
		}
	}
	return exportToAny(ret), nil
}

func (r *Runner) runInterruptible(ctx context.Context, fn func() (goja.Value, error)) (goja.Value, error) {
	done := make(chan struct{})
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		select {
		case <-ctx.Done():
			r.vm.Interrupt(ctx.Err())
		case <-done:
		}
	}()
	value, err := fn()
	close(done)
	<-stopped
	r.vm.ClearInterrupt()
	return value, err
}

func (r *Runner) sanitizeError(err error) error {
	if err == nil {
		return nil
	}
	text := redact.Text(err.Error())
	if r.host != nil {
		text = redact.ReplaceValues(text, r.host.variablesFor(r.pluginID))
	}
	return errors.New(text)
}

func cleanJSError(err error) error {
	if err == nil {
		return nil
	}
	text := err.Error()
	lines := strings.Split(text, "\n")
	if len(lines) > 3 {
		text = strings.Join(lines[:3], " ")
	}
	return errors.New(text)
}

func (r *Runner) registerNativeHelpers() {
	vm := r.vm
	r.registerCheerioHelpers()
	vm.Set("__mf_http", func(call goja.FunctionCall) goja.Value {
		raw := call.Argument(0).String()
		var req jsHTTPRequest
		if err := json.Unmarshal([]byte(raw), &req); err != nil {
			panic(vm.NewGoError(fmt.Errorf("插件网络请求参数错误: %w", err)))
		}
		if r.loading {
			panic(vm.NewGoError(errors.New("插件初始化阶段不执行网络请求")))
		}
		ctx := r.callCtx
		if ctx == nil {
			ctx = context.Background()
		}
		resp, err := r.host.pluginHTTP(ctx, req)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		data, err := json.Marshal(resp)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(string(data))
	})
	vm.Set("__mf_log", func(call goja.FunctionCall) goja.Value {
		level := strings.ToLower(call.Argument(0).String())
		args := append([]goja.Value(nil), call.Arguments[1:]...)
		if len(args) == 1 {
			if list, ok := exportToAny(args[0]).([]any); ok {
				args = args[:0]
				for _, item := range list {
					args = append(args, vm.ToValue(item))
				}
			}
		}
		parts := make([]string, 0, len(args))
		for _, arg := range args {
			if arg == nil || goja.IsUndefined(arg) || goja.IsNull(arg) {
				parts = append(parts, "")
				continue
			}
			if exported := arg.Export(); exported != nil {
				if data, err := json.Marshal(exported); err == nil && len(data) > 0 && data[0] != '"' {
					parts = append(parts, string(data))
					continue
				}
			}
			parts = append(parts, arg.String())
		}
		message := strings.TrimSpace(strings.Join(parts, " "))
		message = redact.Text(message)
		if r.host != nil {
			message = redact.ReplaceValues(message, r.host.variablesFor(r.pluginID))
		}
		if len([]rune(message)) > 300 {
			message = string([]rune(message)[:300]) + "…"
		}
		if message == "" {
			return goja.Undefined()
		}
		switch level {
		case "warn", "warning":
			r.host.logger.Warn("插件日志", "plugin", r.pluginID, "message", message)
		case "error":
			r.host.logger.Error("插件日志", "plugin", r.pluginID, "message", message)
		default:
			r.host.logger.Debug("插件日志", "plugin", r.pluginID, "message", message)
		}
		return goja.Undefined()
	})
	vm.Set("__mf_getUserVariables", func(call goja.FunctionCall) goja.Value {
		values := r.host.variablesFor(r.pluginID)
		data, _ := json.Marshal(values)
		return vm.ToValue(string(data))
	})
	vm.Set("__mf_appVersion", "1.0.0")
	vm.Set("__mf_sleepMs", func(call goja.FunctionCall) goja.Value {
		ms := int64(numberValue(call.Argument(0).Export()))
		if ms <= 0 {
			return goja.Undefined()
		}
		if ms > 2000 {
			ms = 2000
		}
		ctx := r.callCtx
		if ctx == nil {
			ctx = context.Background()
		}
		timer := time.NewTimer(time.Duration(ms) * time.Millisecond)
		defer timer.Stop()
		select {
		case <-ctx.Done():
		case <-timer.C:
		}
		return goja.Undefined()
	})
	r.registerModuleHelpers()
}
