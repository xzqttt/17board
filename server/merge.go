package main

import (
	"encoding/json"
	"maps"
	"sort"
)

const tombstoneRetentionMs = 30 * 24 * 60 * 60 * 1000

func asInt64(v any) int64 {
	switch x := v.(type) {
	case int64:
		return x
	case int:
		return int64(x)
	case float64:
		return int64(x)
	case json.Number:
		i, _ := x.Int64()
		return i
	default:
		return 0
	}
}

func asString(v any) string {
	s, _ := v.(string)
	return s
}

func asMap(v any) map[string]any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return nil
}

func asSlice(v any) []any {
	if s, ok := v.([]any); ok {
		return s
	}
	return nil
}

func cloneMap(src map[string]any) map[string]any {
	if src == nil {
		return map[string]any{}
	}
	raw, err := json.Marshal(src)
	if err != nil {
		out := make(map[string]any, len(src))
		maps.Copy(out, src)
		return out
	}
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		out = make(map[string]any, len(src))
		maps.Copy(out, src)
	}
	return out
}

func pruneDeletedIDs(deleted map[string]any, now int64) map[string]int64 {
	cutoff := now - tombstoneRetentionMs
	out := make(map[string]int64, len(deleted))
	for k, v := range deleted {
		ts := asInt64(v)
		if ts >= cutoff {
			out[k] = ts
		}
	}
	return out
}

func unionDeletedIDs(a, b map[string]any, now int64) map[string]int64 {
	cutoff := now - tombstoneRetentionMs
	out := make(map[string]int64)
	for _, src := range []map[string]any{a, b} {
		for k, v := range src {
			ts := asInt64(v)
			if ts < cutoff {
				continue
			}
			if prev, ok := out[k]; !ok || ts > prev {
				out[k] = ts
			}
		}
	}
	return out
}

func docWins(a, b map[string]any) bool {
	ua, ub := asInt64(a["updatedAt"]), asInt64(b["updatedAt"])
	if ua != ub {
		return ua > ub
	}
	ra, rb := asInt64(a["rev"]), asInt64(b["rev"])
	if ra != rb {
		return ra > rb
	}
	return asString(a["deviceId"]) < asString(b["deviceId"])
}

func elementTime(el map[string]any) int64 {
	if t := asInt64(el["updatedAt"]); t > 0 {
		return t
	}
	return asInt64(el["createdAt"])
}

func mergeElements(
	baseSlice, incSlice []any,
	deleted map[string]int64,
	tieKey string,
) []any {
	byID := make(map[string]map[string]any)
	consider := func(raw any) {
		el := asMap(raw)
		if el == nil {
			return
		}
		id := asString(el["id"])
		if id == "" {
			return
		}
		prev, exists := byID[id]
		if !exists {
			byID[id] = cloneMap(el)
			return
		}
		et, pt := elementTime(el), elementTime(prev)
		if et > pt || (et == pt && asInt64(el[tieKey]) >= asInt64(prev[tieKey])) {
			byID[id] = cloneMap(el)
		}
	}

	for _, r := range baseSlice {
		consider(r)
	}
	for _, r := range incSlice {
		consider(r)
	}

	out := make([]map[string]any, 0, len(byID))
	for id, el := range byID {
		t := elementTime(el)
		if delTs, isDel := deleted[id]; isDel && delTs >= t {
			continue
		}
		delete(deleted, id)
		out = append(out, el)
	}

	sort.Slice(out, func(i, j int) bool {
		zi, zj := asInt64(out[i]["zIndex"]), asInt64(out[j]["zIndex"])
		if zi != zj {
			return zi < zj
		}
		ci, cj := asInt64(out[i]["createdAt"]), asInt64(out[j]["createdAt"])
		if ci != cj {
			return ci < cj
		}
		return asString(out[i]["id"]) < asString(out[j]["id"])
	})

	result := make([]any, len(out))
	for i, el := range out {
		result[i] = el
	}
	return result
}

func mergeScenes(primarySlice, secondarySlice []any, deleted map[string]int64) []any {
	byID := make(map[string]map[string]any)
	order := make([]string, 0)
	add := func(raw any) {
		el := asMap(raw)
		if el == nil {
			return
		}
		id := asString(el["id"])
		if id == "" {
			return
		}
		prev, exists := byID[id]
		if !exists {
			byID[id] = cloneMap(el)
			order = append(order, id)
			return
		}
		if elementTime(el) > elementTime(prev) {
			byID[id] = cloneMap(el)
		}
	}
	for _, r := range primarySlice {
		add(r)
	}
	for _, r := range secondarySlice {
		add(r)
	}

	out := make([]any, 0, len(order))
	for _, id := range order {
		el := byID[id]
		t := elementTime(el)
		if delTs, isDel := deleted[id]; isDel && delTs >= t {
			continue
		}
		delete(deleted, id)
		out = append(out, el)
	}
	return out
}

// MergeBoardDocs performs deterministic conflict-free element-level LWW + tombstone merge.
// Mirrors lib/storage/board_merger.dart on the Flutter client.
func MergeBoardDocs(existing, incoming map[string]any, now int64) map[string]any {
	winner := incoming
	loser := existing
	if docWins(existing, incoming) {
		winner = existing
		loser = incoming
	}

	merged := cloneMap(winner)
	deleted := unionDeletedIDs(asMap(existing["deletedIds"]), asMap(incoming["deletedIds"]), now)

	merged["strokes"] = mergeElements(asSlice(existing["strokes"]), asSlice(incoming["strokes"]), deleted, "zIndex")
	merged["items"] = mergeElements(asSlice(existing["items"]), asSlice(incoming["items"]), deleted, "rev")

	scenes := mergeScenes(asSlice(winner["scenes"]), asSlice(loser["scenes"]), deleted)
	if len(scenes) > 0 {
		merged["scenes"] = scenes
	} else {
		delete(merged, "scenes")
	}

	if len(deleted) > 0 {
		delMap := make(map[string]any, len(deleted))
		for k, v := range deleted {
			delMap[k] = v
		}
		merged["deletedIds"] = delMap
	} else {
		delete(merged, "deletedIds")
	}

	// Prefer incoming viewport on server storage; clients keep local viewport on pull.
	if vp := asMap(incoming["viewport"]); vp != nil {
		merged["viewport"] = cloneMap(vp)
	} else if vp := asMap(existing["viewport"]); vp != nil {
		merged["viewport"] = cloneMap(vp)
	}

	// Ensure createdAt reflects the earliest creation timestamp.
	ce, ci := asInt64(existing["createdAt"]), asInt64(incoming["createdAt"])
	if ce > 0 && (ci == 0 || ce < ci) {
		merged["createdAt"] = ce
	} else if ci > 0 {
		merged["createdAt"] = ci
	}

	return merged
}
