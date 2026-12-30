package com.friendsheet.journal

// What the birthdays' widget shows on a day (ISSUE-021; vault 05_DESIGN/widget-urodzin.md) — without Android, so JUnit
// tests it (src/test/). The rules of dates (29 February, the turn of the year) are the app's: birthday_calendar.dart
// writes every birthday as a day; here only the days between are counted.

/** One person's birthday on one day, as `lib/widget/birthday_widget.dart` wrote it. */
data class Birthday(
    val person: Int,
    val name: String,
    /** Days since 1 January 1970. */
    val day: Long,
    val date: String,
) {
    /** This birthday of this year, for "Złożone". */
    val key: String get() = "$person:$day"
}

/** What the widget shows on one day. */
data class BirthdayView(
    /** Today, then the past ones, then those ahead. */
    val near: List<Birthday>,
    /** The people of the nearest day after them — only when [near] is empty. */
    val next: List<Birthday>,
    /** The birthdays of these days put away with "Złożone", in the order they were. */
    val done: List<Birthday>,
)

object BirthdayRules {
    const val DAYS_AHEAD = 7L
    const val DAYS_BACK = 2L

    fun on(today: Long, all: List<Birthday>, done: List<String>): BirthdayView {
        val inReach = all.filter { it.day - today in -DAYS_BACK..DAYS_AHEAD }
        val (away, near) = inReach.partition { it.key in done }
        val ahead = all.filter { it.day > today + DAYS_AHEAD }
        val nextDay = ahead.minOfOrNull { it.day }
        return BirthdayView(
            // Today first, then what is late — both can be done now — then the days ahead. Within a day the file's order.
            near = near.sortedBy { (it.day - today).let { days -> if (days <= 0) -days else DAYS_BACK + days } },
            next = if (near.isEmpty()) ahead.filter { it.day == nextDay } else emptyList(),
            done = away.sortedBy { done.indexOf(it.key) },
        )
    }

    /** [done] without the birthdays nobody will see again, so the list does not grow for years. */
    fun kept(today: Long, done: List<String>): List<String> =
        done.filter { (it.substringAfter(':').toLongOrNull() ?: 0) >= today - DAYS_BACK }
}
