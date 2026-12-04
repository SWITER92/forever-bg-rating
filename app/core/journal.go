package core

import (
	"sort"
	"strconv"
	"strings"
)

// Battle is one record from the addon's journal, as the player saw it.
type Battle struct {
	Seq      int    `json:"seq"`
	Map      int    `json:"map"`
	MapName  string `json:"mapName"`
	EnterAt  int64  `json:"enterAt"`
	EndAt    int64  `json:"endAt"`
	Res      string `json:"res"` // win, loss, left, draw, unknown
	Solo     bool   `json:"solo"`
	Players  int    `json:"players"`
	LeftEarly int   `json:"leftEarly"`
	KB       int    `json:"kb"`
	HK       int    `json:"hk"`
	Deaths   int    `json:"deaths"`
	Dmg      int    `json:"dmg"`
	Heal     int    `json:"heal"`
	HasStats bool   `json:"hasStats"`
	Place    int    `json:"place"` // by damage, or by healing for healers, within the team
	ByHeal   bool   `json:"byHeal"`
}

type MapStat struct {
	Name string `json:"name"`
	W    int    `json:"w"`
	L    int    `json:"l"`
}

type CharStats struct {
	Total   int       `json:"total"`
	Solo    int       `json:"solo"`
	Group   int       `json:"group"`
	W       int       `json:"w"`
	L       int       `json:"l"`
	Left    int       `json:"left"`
	Maps    []MapStat `json:"maps"`
	AvgDmg  int       `json:"avgDmg"`
	AvgHeal int       `json:"avgHeal"`
	AvgHK   int       `json:"avgHk"`
	BestDmg int       `json:"bestDmg"`
	BestHeal int      `json:"bestHeal"`
	Streak  int       `json:"streak"` // +n wins in a row, -n defeats in a row (solo)
}

type Character struct {
	ID      string    `json:"id"`
	Name    string    `json:"name"`
	Realm   string    `json:"realm"`
	Faction string    `json:"faction"`
	Class   string    `json:"cls"`
	Stats   CharStats `json:"stats"`
	Battles []Battle  `json:"battles"` // newest first
}

var fieldIdx = func() map[string]int {
	names := []string{"v", "seq", "prev", "guid", "name", "realm", "fac", "lvl",
		"map", "mapName", "qAt", "qGrp", "qAsGrp", "party",
		"enterAt", "endAt", "dur", "winner", "team", "res",
		"hk0", "hk1", "score", "left", "partial"}
	m := map[string]int{}
	for i, n := range names {
		m[n] = i
	}
	return m
}()

func atoi(s string) int {
	v, _ := strconv.Atoi(s)
	return v
}

// ParseJournal turns an export text into a character with battles and stats.
func ParseJournal(ex Export) Character {
	c := Character{ID: ex.Char}
	lines := strings.Split(strings.TrimSpace(ex.Text), "\n")
	var battles []Battle
	for _, line := range lines[1:] {
		canon := line
		if i := strings.LastIndex(line, "#"); i >= 0 {
			canon = line[:i]
		}
		f := strings.Split(canon, "~")
		if len(f) != len(fieldIdx) {
			continue
		}
		get := func(k string) string { return decodeField(f[fieldIdx[k]]) }
		b := Battle{
			Seq: atoi(get("seq")), Map: atoi(get("map")), MapName: get("mapName"),
			EnterAt: int64(atoi(get("enterAt"))), EndAt: int64(atoi(get("endAt"))),
			Res: get("res"), Solo: !(get("qGrp") == "1" || get("qAsGrp") == "1"),
		}
		guid := get("guid")
		c.Name, c.Realm, c.Faction = get("name"), get("realm"), get("fac")
		if l := f[fieldIdx["left"]]; l != "" {
			b.LeftEarly = len(strings.Split(l, ","))
		}
		type row struct{ g string; t, kb, hk, d, dmg, heal int; cls string }
		var rows []row
		if s := f[fieldIdx["score"]]; s != "" {
			for _, r := range strings.Split(s, ";") {
				cells := strings.Split(r, ",")
				if len(cells) != 10 {
					continue
				}
				rows = append(rows, row{decodeField(cells[0]), atoi(cells[2]), atoi(cells[3]), atoi(cells[4]),
					atoi(cells[5]), atoi(cells[6]), atoi(cells[7]), decodeField(cells[9])})
			}
		}
		b.Players = len(rows)
		for _, r := range rows {
			if r.g != guid {
				continue
			}
			b.KB, b.HK, b.Deaths, b.Dmg, b.Heal, b.HasStats = r.kb, r.hk, r.d, r.dmg, r.heal, true
			if r.cls != "" {
				c.Class = r.cls
			}
			b.ByHeal = r.heal > r.dmg
			b.Place = 1
			for _, o := range rows {
				if o.t != r.t {
					continue
				}
				if (b.ByHeal && o.heal > r.heal) || (!b.ByHeal && o.dmg > r.dmg) {
					b.Place++
				}
			}
		}
		battles = append(battles, b)
	}
	sort.Slice(battles, func(i, j int) bool { return battles[i].Seq > battles[j].Seq })
	c.Battles = battles
	c.Stats = statsOf(battles)
	return c
}

func statsOf(bs []Battle) CharStats {
	s := CharStats{Total: len(bs)}
	maps := map[string]*MapStat{}
	var order []string
	n, dmg, heal, hk := 0, 0, 0, 0
	streakDone := false
	for _, b := range bs { // newest first
		if !b.Solo {
			s.Group++
			continue
		}
		s.Solo++
		m := maps[b.MapName]
		if m == nil {
			m = &MapStat{Name: b.MapName}
			maps[b.MapName] = m
			order = append(order, b.MapName)
		}
		switch b.Res {
		case "win":
			s.W++
			m.W++
		case "loss":
			s.L++
			m.L++
		case "left":
			s.Left++
			m.L++
		}
		if !streakDone {
			switch {
			case b.Res == "win" && s.Streak >= 0:
				s.Streak++
			case (b.Res == "loss" || b.Res == "left") && s.Streak <= 0:
				s.Streak--
			default:
				streakDone = true
			}
		}
		if b.HasStats {
			n++
			dmg += b.Dmg
			heal += b.Heal
			hk += b.HK
			if b.Dmg > s.BestDmg {
				s.BestDmg = b.Dmg
			}
			if b.Heal > s.BestHeal {
				s.BestHeal = b.Heal
			}
		}
	}
	if n > 0 {
		s.AvgDmg, s.AvgHeal, s.AvgHK = dmg/n, heal/n, hk/n
	}
	for _, k := range order {
		s.Maps = append(s.Maps, *maps[k])
	}
	sort.SliceStable(s.Maps, func(i, j int) bool { return s.Maps[i].W+s.Maps[i].L > s.Maps[j].W+s.Maps[j].L })
	return s
}
