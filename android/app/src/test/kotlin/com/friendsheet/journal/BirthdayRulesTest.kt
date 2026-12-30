package com.friendsheet.journal

import org.junit.Assert.assertEquals
import org.junit.Test

/** ISSUE-021: what the widget shows on a day (vault 05_DESIGN/widget-urodzin.md). Only made-up people. */
class BirthdayRulesTest {
    private val today = 20817L

    private fun birthday(person: Int, days: Long) = Birthday(person, "Testowa Osoba $person", today + days, "")

    private fun near(all: List<Birthday>, done: List<String> = emptyList()) =
        BirthdayRules.on(today, all, done).near.map { it.day - today }

    @Test
    fun `from two days back to seven ahead, today first, then the late ones, then those ahead`() {
        val all = (-10L..30L).map { birthday((it + 11).toInt(), it) }
        assertEquals(listOf<Long>(0, -1, -2, 1, 2, 3, 4, 5, 6, 7), near(all))
        assertEquals(emptyList<Birthday>(), BirthdayRules.on(today, all, emptyList()).next)
    }

    @Test
    fun `within a day the order of the file`() {
        val all = listOf(birthday(9, 0), birthday(3, 0), birthday(7, 0))
        assertEquals(listOf(9, 3, 7), BirthdayRules.on(today, all, emptyList()).near.map { it.person })
    }

    @Test
    fun `nobody in reach - everyone of the nearest day`() {
        val all = listOf(birthday(1, -3), birthday(2, 8), birthday(3, 8), birthday(4, 9))
        val view = BirthdayRules.on(today, all, emptyList())
        assertEquals(emptyList<Birthday>(), view.near)
        assertEquals(listOf(2, 3), view.next.map { it.person })
    }

    @Test
    fun `done goes away for this year only, and the next ones come when nothing is left`() {
        val all = listOf(birthday(1, 0), birthday(2, 20), birthday(1, 365))
        val view = BirthdayRules.on(today, all, listOf(all[0].key))
        assertEquals(emptyList<Birthday>(), view.near)
        assertEquals(listOf(2), view.next.map { it.person })
        assertEquals(listOf(1), view.done.map { it.person })
        // A year later the same person is back.
        assertEquals(
            listOf(1),
            BirthdayRules.on(today + 365, all, listOf(all[0].key)).near.map { it.person },
        )
    }

    @Test
    fun `done in the order it was put away, without those out of reach`() {
        val all = listOf(birthday(1, 0), birthday(2, -1), birthday(3, -5))
        val done = listOf(all[2].key, all[1].key, all[0].key)
        assertEquals(listOf(2, 1), BirthdayRules.on(today, all, done).done.map { it.person })
    }

    @Test
    fun `the list of done does not grow for years`() {
        val done = listOf(birthday(1, -400).key, birthday(2, -3).key, birthday(3, -2).key, birthday(4, 0).key, "x")
        assertEquals(done.subList(2, 4), BirthdayRules.kept(today, done))
    }

    @Test
    fun `no birthdays at all`() {
        assertEquals(BirthdayView(emptyList(), emptyList(), emptyList()), BirthdayRules.on(today, emptyList(), emptyList()))
    }
}
