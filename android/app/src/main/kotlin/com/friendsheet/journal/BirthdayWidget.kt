package com.friendsheet.journal

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.text.SpannableString
import android.text.style.StyleSpan
import android.view.View
import android.widget.RemoteViews
import androidx.core.widget.RemoteViewsCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.Calendar
import java.util.TimeZone

/**
 * The birthdays on the home screen (ISSUE-021; vault 05_DESIGN/widget-urodzin.md — the element numbers in comments are
 * its #). Draws from the file the app wrote (`lib/widget/birthday_widget.dart`), never from the database: a second
 * SQLite in the process would not see the Dart side's locks (https://www.sqlite.org/howtocorrupt.html, 2.3).
 */
class BirthdayWidget : AppWidgetProvider() {
    /** Placed, after a restart of the phone or an update of the app, and once a day (birthday_widget.xml). */
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = refresh(context)

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle?) =
        refresh(context)

    override fun onDisabled(context: Context) = alarms(context).cancel(midnight(context))

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            // A new day, or a clock that says so.
            MIDNIGHT, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> refresh(context)
        }
    }

    companion object {
        private const val MIDNIGHT = "com.friendsheet.journal.MIDNIGHT"

        /** Written by the app; `birthdayWidgetFile` in Dart. */
        private const val FILE = "birthday_widget.json"
        private const val PREFERENCES = "birthday_widget"
        private const val DONE = "done"

        /** From Android 12 a shorter window is lengthened to this one; an exact alarm would need a permission. */
        private const val WINDOW_MS = 10 * 60 * 1000L

        /** Below this width, in dp by the text's size, "Złożone" stands under the date, not beside it. */
        private const val WIDE_DP = 300

        /**
         * A second "Złożone" this soon is an impatient one: the launcher shows the change after about a second, and the
         * next person has just moved under the finger.
         */
        private const val SAME_TOUCH_MS = 1500L
        private var putAwayAt = -SAME_TOUCH_MS

        private val DISCS = intArrayOf(
            R.drawable.widget_disc_0, R.drawable.widget_disc_1, R.drawable.widget_disc_2, R.drawable.widget_disc_3,
            R.drawable.widget_disc_4, R.drawable.widget_disc_5, R.drawable.widget_disc_6, R.drawable.widget_disc_7,
        )

        /** Draws every placed widget for today and asks to be woken after midnight; nothing when there is none. */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, BirthdayWidget::class.java))
            if (ids.isEmpty()) return
            val today = today()
            val all = read(context)
            val view = all?.let { BirthdayRules.on(today, it, done(context)) }
            for (id in ids) {
                manager.updateAppWidget(id, draw(context, id, manager.getAppWidgetOptions(id), today, all, view))
            }
            // Not a wake-up: a phone asleep at midnight gets it when it wakes.
            alarms(context).setWindow(AlarmManager.RTC, nextMidnight(), WINDOW_MS, midnight(context))
        }

        /** "Złożone": [key] goes away until next year. */
        fun putAway(context: Context, key: String) {
            val now = SystemClock.elapsedRealtime()
            if (now - putAwayAt < SAME_TOUCH_MS) return
            putAwayAt = now
            save(context, BirthdayRules.kept(today(), done(context)) - key + key)
            refresh(context)
        }

        /** "Cofnij": the one put away last, of those the widget would show now, comes back. */
        fun bringBack(context: Context) {
            val done = done(context)
            val last = BirthdayRules.on(today(), read(context).orEmpty(), done).done.lastOrNull()
            if (last != null) save(context, done - last.key)
            putAwayAt = -SAME_TOUCH_MS
            refresh(context)
        }

        private fun draw(
            context: Context,
            id: Int,
            options: Bundle,
            today: Long,
            all: List<Birthday>?,
            view: BirthdayView?,
        ): RemoteViews {
            val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, WIDE_DP)
            val narrow = width / context.resources.configuration.fontScale < WIDE_DP
            val rows = RemoteViewsCompat.RemoteCollectionItems.Builder().setHasStableIds(false).setViewTypeCount(3)
            var at = 0L
            fun add(row: RemoteViews) {
                rows.addItem(at++, row)
            }
            if (view == null || view.near.isEmpty()) {
                val text = when {
                    // The app has not written yet, or its three years are over.
                    view == null || all!!.isNotEmpty() && view.next.isEmpty() && view.done.isEmpty() ->
                        R.string.birthdays_open_app
                    all!!.isEmpty() -> R.string.birthdays_none_known
                    view.done.isNotEmpty() -> R.string.birthdays_all_done
                    else -> R.string.birthdays_nobody
                }
                add(sentence(context, text, narrow))
            }
            for (birthday in view?.near.orEmpty() + view?.next.orEmpty()) add(person(context, birthday, today, narrow))

            return RemoteViews(context.packageName, R.layout.birthday_widget).apply {
                RemoteViewsCompat.setRemoteAdapter(context, this, id, R.id.birthday_rows, rows.build())
                setPendingIntentTemplate(R.id.birthday_rows, touch(context))
                setOnClickPendingIntent(R.id.birthday_title, touch(context, 1, WidgetTouch.openApp()))
                // #W4: beside the title, not at the list's end, so a mistake is seen at once. RemoteViews reach a widget
                // already drawn, hence both ways.
                val done = view?.done.orEmpty()
                val last = done.lastOrNull()
                setViewVisibility(R.id.birthday_undo, if (last == null) View.GONE else View.VISIBLE)
                setViewVisibility(R.id.birthday_done_count, if (last == null || narrow) View.GONE else View.VISIBLE)
                if (last != null) {
                    setTextViewText(
                        R.id.birthday_done_count,
                        context.getString(R.string.birthdays_done_count, done.size),
                    )
                    setContentDescription(
                        R.id.birthday_undo,
                        context.getString(R.string.birthday_when, context.getString(R.string.birthdays_undo), last.name),
                    )
                    setOnClickPendingIntent(R.id.birthday_undo, touch(context, 2, WidgetTouch.bringBack()))
                }
            }
        }

        /** #W2, #W3. */
        private fun person(context: Context, birthday: Birthday, today: Long, narrow: Boolean): RemoteViews {
            val days = (birthday.day - today).toInt()
            val words = context.resources.let {
                when {
                    days == 0 -> it.getString(R.string.birthday_today)
                    days == 1 -> it.getString(R.string.birthday_tomorrow)
                    days == -1 -> it.getString(R.string.birthday_yesterday)
                    days > 0 -> it.getString(R.string.birthday_in_days, days)
                    else -> it.getString(R.string.birthday_days_ago, -days)
                }
            }
            val date = context.getString(R.string.birthday_when, words, birthday.date)
            val layout = if (narrow) R.layout.birthday_row_narrow else R.layout.birthday_row
            return RemoteViews(context.packageName, layout).apply {
                setTextViewText(R.id.birthday_name, if (days == 0) bold(birthday.name) else birthday.name)
                // Two views instead of a colour set here: the launcher picks light or dark from the layout by itself.
                setTextViewText(R.id.birthday_day_today, date)
                setTextViewText(R.id.birthday_day, date)
                setViewVisibility(R.id.birthday_day_today, if (days == 0) View.VISIBLE else View.GONE)
                setViewVisibility(R.id.birthday_day, if (days == 0) View.GONE else View.VISIBLE)
                if (!narrow) {
                    val name = birthday.name.trim()
                    val end = if (name.isEmpty()) 0 else name.offsetByCodePoints(0, 1)
                    setTextViewText(R.id.birthday_disc, if (end == 0) "?" else name.substring(0, end).uppercase())
                    setInt(R.id.birthday_disc, "setBackgroundResource", DISCS[birthday.person % DISCS.size])
                }
                setContentDescription(
                    R.id.birthday_row,
                    context.getString(R.string.birthday_when, birthday.name, date),
                )
                setOnClickFillInIntent(R.id.birthday_row, WidgetTouch.open(birthday.person))
                // Only what can be done now: put away ahead of time, a birthday would not remind on its day.
                setViewVisibility(R.id.birthday_done, if (days <= 0) View.VISIBLE else View.GONE)
                setContentDescription(
                    R.id.birthday_done,
                    context.getString(R.string.birthday_when, context.getString(R.string.birthday_done), birthday.name),
                )
                setOnClickFillInIntent(R.id.birthday_done, WidgetTouch.putAway(birthday.key))
            }
        }

        /** Only today's name is bold: who it is today is seen without reading the dates. */
        private fun bold(name: String) =
            SpannableString(name).apply { setSpan(StyleSpan(Typeface.BOLD), 0, length, 0) }

        /** #W5. */
        private fun sentence(context: Context, text: Int, narrow: Boolean) =
            RemoteViews(context.packageName, R.layout.birthday_sentence).apply {
                setTextViewText(R.id.birthday_sentence, context.getString(text))
                setViewVisibility(R.id.birthday_cake, if (narrow) View.GONE else View.VISIBLE)
                setOnClickFillInIntent(R.id.birthday_sentence_row, WidgetTouch.openApp())
            }

        /** The rows of a list share one intent, filled in by the row touched — hence mutable, and to our own class. */
        private fun touch(context: Context): PendingIntent = PendingIntent.getActivity(
            context,
            0,
            Intent(context, WidgetTouch::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0,
        )

        /** A touch outside the list; [code] keeps the two apart. */
        private fun touch(context: Context, code: Int, what: Intent): PendingIntent = PendingIntent.getActivity(
            context,
            code,
            Intent(context, WidgetTouch::class.java).putExtras(what),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun midnight(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, BirthdayWidget::class.java).setAction(MIDNIGHT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        private fun alarms(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

        /** Today on the phone's calendar, as days since 1 January 1970 (java.time needs Android 8). */
        private fun today(): Long {
            val now = System.currentTimeMillis()
            return Math.floorDiv(now + TimeZone.getDefault().getOffset(now), 24 * 60 * 60 * 1000L)
        }

        private fun nextMidnight(): Long = Calendar.getInstance().run {
            add(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            timeInMillis
        }

        /** The birthdays the app wrote; null — none written yet, or not readable. */
        private fun read(context: Context): List<Birthday>? = try {
            val rows = JSONObject(File(context.filesDir, FILE).readText()).getJSONArray("birthdays")
            List(rows.length()) { i ->
                rows.getJSONObject(i).run {
                    Birthday(getInt("person"), getString("name"), getLong("day"), getString("date"))
                }
            }
        } catch (_: Exception) {
            null
        }

        private fun preferences(context: Context) =
            context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

        private fun done(context: Context): List<String> =
            preferences(context).getString(DONE, null)?.split(' ')?.filter { it.isNotEmpty() }.orEmpty()

        private fun save(context: Context, done: List<String>) =
            preferences(context).edit().putString(DONE, done.joinToString(" ")).apply()
    }
}

/**
 * A touch on the widget (no window of its own): opens the app or a person, or does "Złożone" and "Cofnij". The rows of
 * a widget's list can only fill in one shared intent, and only an activity may open another one from the home screen.
 */
class WidgetTouch : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        when (intent.getStringExtra(WHAT)) {
            OPEN -> startActivity(
                // As the app's icon opens it, so the recent apps keep one card of it; the app's one window, brought
                // back with whatever was open in it, never a second one.
                Intent(this, MainActivity::class.java)
                    .setAction(Intent.ACTION_MAIN)
                    .addCategory(Intent.CATEGORY_LAUNCHER)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    )
                    .putExtras(intent),
            )
            PUT_AWAY -> intent.getStringExtra(KEY)?.let { BirthdayWidget.putAway(this, it) }
            BRING_BACK -> BirthdayWidget.bringBack(this)
        }
        finish()
    }

    companion object {
        const val PERSON = "person"
        private const val WHAT = "what"
        private const val KEY = "key"
        private const val OPEN = "open"
        private const val PUT_AWAY = "putAway"
        private const val BRING_BACK = "bringBack"

        fun open(person: Int): Intent = openApp().putExtra(PERSON, person)

        fun openApp(): Intent = Intent().putExtra(WHAT, OPEN)

        fun putAway(key: String): Intent = Intent().putExtra(WHAT, PUT_AWAY).putExtra(KEY, key)

        fun bringBack(): Intent = Intent().putExtra(WHAT, BRING_BACK)
    }
}

/**
 * The app's side of the widget: draws it after the app wrote its file, and hands over the person touched. The app asks
 * for the person itself ([takePerson][onMethodCall]) — at its start, and when told that one was touched — so a touch
 * that comes before Dart listens is not lost.
 */
class WidgetChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    private var person: Int? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "refresh" -> {
                BirthdayWidget.refresh(context)
                result.success(null)
            }
            "takePerson" -> {
                result.success(person)
                person = null
            }
            else -> result.notImplemented()
        }
    }

    /** The person of [intent], if it came from a touch on the widget. */
    fun touched(intent: Intent) {
        if (!intent.hasExtra(WidgetTouch.PERSON)) return
        person = intent.getIntExtra(WidgetTouch.PERSON, 0)
        channel.invokeMethod("personTouched", null)
    }

    companion object {
        const val CHANNEL = "com.friendsheet.journal/widget"
    }
}
