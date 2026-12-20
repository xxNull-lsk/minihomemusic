package plugins

import (
	"bytes"
	"strings"

	"github.com/andybalholm/cascadia"
	"github.com/dop251/goja"
	"golang.org/x/net/html"
)

func (r *Runner) initHTML() {
	if r.htmlNodes == nil {
		r.htmlNodes = make(map[int]*html.Node)
		r.htmlIDs = make(map[*html.Node]int)
		r.selectorCache = make(map[string]cascadia.Selector)
	}
}

func (r *Runner) storeHTMLNode(node *html.Node) int {
	if id, ok := r.htmlIDs[node]; ok {
		return id
	}
	r.htmlNextID++
	id := r.htmlNextID
	r.htmlNodes[id] = node
	r.htmlIDs[node] = id
	for child := node.FirstChild; child != nil; child = child.NextSibling {
		r.storeHTMLNode(child)
	}
	return id
}

func (r *Runner) htmlNode(id int) *html.Node {
	return r.htmlNodes[id]
}

func (r *Runner) compileSelector(selector string) (cascadia.Selector, error) {
	selector = strings.TrimSpace(selector)
	if cached, ok := r.selectorCache[selector]; ok {
		return cached, nil
	}
	compiled, err := cascadia.Compile(selector)
	if err != nil {
		return nil, err
	}
	r.selectorCache[selector] = compiled
	return compiled, nil
}

func (r *Runner) registerCheerioHelpers() {
	r.initHTML()
	vm := r.vm
	vm.Set("__mf_html_parse", func(call goja.FunctionCall) goja.Value {
		doc, err := html.Parse(strings.NewReader(call.Argument(0).String()))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(r.storeHTMLNode(doc))
	})
	vm.Set("__mf_html_select", func(call goja.FunctionCall) goja.Value {
		root := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		selector := strings.TrimSpace(call.Argument(1).String())
		includeRoot := call.Argument(2).ToBoolean()
		if root == nil {
			return vm.ToValue([]int{})
		}
		compiled, err := r.compileSelector(selector)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		ids := make([]int, 0)
		seen := make(map[*html.Node]bool)
		if includeRoot && root.Type == html.ElementNode && compiled(root) {
			if id, ok := r.htmlIDs[root]; ok {
				ids = append(ids, id)
				seen[root] = true
			}
		}
		for _, node := range cascadia.QueryAll(root, compiled) {
			if !includeRoot && node == root {
				continue
			}
			if seen[node] {
				continue
			}
			if id, ok := r.htmlIDs[node]; ok {
				ids = append(ids, id)
				seen[node] = true
			}
		}
		return vm.ToValue(ids)
	})
	vm.Set("__mf_html_text", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue("")
		}
		var b strings.Builder
		var walk func(*html.Node)
		walk = func(n *html.Node) {
			if n.Type == html.TextNode {
				b.WriteString(n.Data)
			}
			for child := n.FirstChild; child != nil; child = child.NextSibling {
				walk(child)
			}
		}
		walk(node)
		return vm.ToValue(b.String())
	})
	vm.Set("__mf_html_inner", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue("")
		}
		var b bytes.Buffer
		for child := node.FirstChild; child != nil; child = child.NextSibling {
			_ = html.Render(&b, child)
		}
		return vm.ToValue(b.String())
	})
	vm.Set("__mf_html_outer", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue("")
		}
		var b bytes.Buffer
		_ = html.Render(&b, node)
		return vm.ToValue(b.String())
	})
	vm.Set("__mf_html_attr", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		name := call.Argument(1).String()
		if node == nil || node.Type != html.ElementNode {
			return goja.Undefined()
		}
		for _, attr := range node.Attr {
			if strings.EqualFold(attr.Key, name) {
				return vm.ToValue(attr.Val)
			}
		}
		return goja.Undefined()
	})
	vm.Set("__mf_html_set_attr", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil || node.Type != html.ElementNode {
			return goja.Undefined()
		}
		name := call.Argument(1).String()
		value := call.Argument(2)
		if value == nil || goja.IsUndefined(value) || goja.IsNull(value) {
			next := node.Attr[:0]
			for _, attr := range node.Attr {
				if !strings.EqualFold(attr.Key, name) {
					next = append(next, attr)
				}
			}
			node.Attr = next
			return goja.Undefined()
		}
		val := value.String()
		for i := range node.Attr {
			if strings.EqualFold(node.Attr[i].Key, name) {
				node.Attr[i].Val = val
				return goja.Undefined()
			}
		}
		node.Attr = append(node.Attr, html.Attribute{Key: strings.ToLower(name), Val: val})
		return goja.Undefined()
	})
	vm.Set("__mf_html_children", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		ids := make([]int, 0)
		if node != nil {
			for child := node.FirstChild; child != nil; child = child.NextSibling {
				if child.Type == html.ElementNode {
					if id, ok := r.htmlIDs[child]; ok {
						ids = append(ids, id)
					}
				}
			}
		}
		return vm.ToValue(ids)
	})
	vm.Set("__mf_html_parent", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil || node.Parent == nil || node.Parent.Type == html.DocumentNode {
			return vm.ToValue(0)
		}
		if id, ok := r.htmlIDs[node.Parent]; ok {
			return vm.ToValue(id)
		}
		return vm.ToValue(0)
	})
	vm.Set("__mf_html_next", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue(0)
		}
		for sibling := node.NextSibling; sibling != nil; sibling = sibling.NextSibling {
			if sibling.Type == html.ElementNode {
				if id, ok := r.htmlIDs[sibling]; ok {
					return vm.ToValue(id)
				}
			}
		}
		return vm.ToValue(0)
	})
	vm.Set("__mf_html_prev", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue(0)
		}
		for sibling := node.PrevSibling; sibling != nil; sibling = sibling.PrevSibling {
			if sibling.Type == html.ElementNode {
				if id, ok := r.htmlIDs[sibling]; ok {
					return vm.ToValue(id)
				}
			}
		}
		return vm.ToValue(0)
	})
	vm.Set("__mf_html_matches", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		selector := call.Argument(1).String()
		compiled, err := r.compileSelector(selector)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		if node == nil || node.Type != html.ElementNode {
			return vm.ToValue(false)
		}
		return vm.ToValue(compiled(node))
	})
	vm.Set("__mf_html_closest", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		selector := call.Argument(1).String()
		compiled, err := r.compileSelector(selector)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		for current := node; current != nil; current = current.Parent {
			if current.Type != html.ElementNode {
				continue
			}
			if compiled(current) {
				if id, ok := r.htmlIDs[current]; ok {
					return vm.ToValue(id)
				}
			}
		}
		return vm.ToValue(0)
	})
	vm.Set("__mf_html_tag", func(call goja.FunctionCall) goja.Value {
		node := r.htmlNode(int(numberValue(call.Argument(0).Export())))
		if node == nil {
			return vm.ToValue("")
		}
		return vm.ToValue(node.Data)
	})
}
