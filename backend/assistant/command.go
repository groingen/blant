package assistant

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

type Command struct {
	Title, Date, End, Error string
}

var (
	isoDate   = regexp.MustCompile(`\b(\d{4}-\d{2}-\d{2})\b`)
	localDate = regexp.MustCompile(`\b(\d{1,2})\.(\d{1,2})\.(\d{4})\b`)
	clock     = regexp.MustCompile(`(?i)(^|[^\pL\pN_])в\s+([0-9][0-9:]*)`)
	relative  = regexp.MustCompile(`(?i)(^|[^\pL\pN_])(послезавтра|завтра|сегодня)($|[^\pL\pN_])`)
)

func Parse(title, kind string, now time.Time) Command {
	const dateFormat = "2006-01-02"
	var date time.Time
	var err error
	switch {
	case isoDate.MatchString(title):
		part := isoDate.FindStringSubmatch(title)
		date, err = time.ParseInLocation(dateFormat, part[1], now.Location())
		title = strings.Replace(title, part[0], "", 1)
	case localDate.MatchString(title):
		part := localDate.FindStringSubmatch(title)
		d, _ := strconv.Atoi(part[1])
		m, _ := strconv.Atoi(part[2])
		date, err = time.ParseInLocation(dateFormat, fmt.Sprintf("%s-%02d-%02d", part[3], m, d), now.Location())
		title = strings.Replace(title, part[0], "", 1)
	default:
		if sub := relative.FindStringSubmatchIndex(title); sub != nil {
			word := title[sub[4]:sub[5]]
			days := map[string]int{"сегодня": 0, "завтра": 1, "послезавтра": 2}[strings.ToLower(word)]
			date = now.AddDate(0, 0, days)
			title = title[:sub[4]] + title[sub[5]:]
		}
	}
	if err != nil {
		return Command{Error: "Такой даты не существует."}
	}
	hour, minute := -1, 0
	if part := clock.FindStringSubmatch(title); part != nil {
		pieces := strings.Split(part[2], ":")
		hour, err = strconv.Atoi(pieces[0])
		invalid := err != nil || len(pieces[0]) > 2 || hour > 23 || len(pieces) > 2
		if len(pieces) == 2 {
			minute, err = strconv.Atoi(pieces[1])
			invalid = invalid || err != nil || len(pieces[1]) != 2 || minute > 59
		}
		if invalid {
			return Command{Error: "Некорректное время. Пример: в 15:30."}
		}
		title = strings.Replace(title, part[0], part[1], 1)
	}
	title = strings.Join(strings.Fields(title), " ")
	if title == "" {
		return Command{Error: "Добавьте название задачи или события."}
	}
	if utf8.RuneCountInString(title) > 1024 {
		return Command{Error: "Слишком длинное название (максимум 1024 символа)."}
	}
	cmd := Command{Title: title}
	if kind == "create_event" {
		if date.IsZero() || hour == -1 {
			return Command{Error: "Укажите дату и время: «Событие: встреча завтра в 15:00»."}
		}
		start := time.Date(date.Year(), date.Month(), date.Day(), hour, minute, 0, 0, now.Location())
		if start.Hour() != hour || start.Minute() != minute {
			return Command{Error: "Это время недоступно в вашем часовом поясе."}
		}
		cmd.Date = start.UTC().Format(time.RFC3339)
		cmd.End = start.Add(time.Hour).UTC().Format(time.RFC3339)
	} else {
		if hour != -1 {
			return Command{Error: "Google Tasks хранит только дату срока. Для точного времени создайте событие в календаре."}
		}
		if !date.IsZero() {
			cmd.Date = date.Format(dateFormat)
		}
	}
	return cmd
}
