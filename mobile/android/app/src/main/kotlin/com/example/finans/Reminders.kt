package com.example.finans

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import org.json.JSONArray

private const val CHANNEL = "payments"
private const val HOUR = 9

private fun prefs(context: Context) = context.getSharedPreferences("reminders", Context.MODE_PRIVATE)

/** items: [{"id": 1, "text": "...", "dates": ["2027-01-19", ...]}]; boş liste hatırlatmaları kapatır. */
fun setReminders(context: Context, items: String) {
    prefs(context).edit().putString("items", items).apply()
    checkReminders(context)
}

/** Saat 09:00'u geçtiyse ödemeleri bildirir ve sonraki 09:00 için alarm kurar. */
private fun checkReminders(context: Context) {
    val alarms = context.getSystemService(AlarmManager::class.java)
    val intent = PendingIntent.getBroadcast(
        context, 0, Intent(context, ReminderReceiver::class.java), PendingIntent.FLAG_IMMUTABLE
    )
    if (JSONArray(prefs(context).getString("items", "[]")).length() == 0) {
        alarms.cancel(intent)
        return
    }
    val next = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, HOUR)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }
    if (next.timeInMillis <= System.currentTimeMillis()) {
        showDue(context)
        next.add(Calendar.DAY_OF_MONTH, 1)
    }
    // setInexactRepeating günlük alarmı 18 saate kadar geciktirebildiği için pencereyi kendimiz veriyoruz.
    alarms.setWindow(AlarmManager.RTC_WAKEUP, next.timeInMillis, 30 * 60 * 1000L, intent)
}

/** Bugün ve yarın ödenecekleri bildirir; aynı ödeme ikinci kez bildirilmez. */
private fun showDue(context: Context) {
    val format = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    val day = Calendar.getInstance()
    val today = format.format(day.time)
    day.add(Calendar.DAY_OF_MONTH, 1)
    val titles = mapOf(today to "Bugün ödeme var", format.format(day.time) to "Yarın ödeme var")

    val manager = context.getSystemService(NotificationManager::class.java)
    if (Build.VERSION.SDK_INT >= 26) {
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Ödeme hatırlatmaları", NotificationManager.IMPORTANCE_DEFAULT)
        )
    }
    val open = PendingIntent.getActivity(
        context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
    )
    val shown = prefs(context).getStringSet("shown", emptySet())!!
        .filter { it.substringBefore(':') >= today }.toMutableSet()
    val items = JSONArray(prefs(context).getString("items", "[]"))
    for (i in 0 until items.length()) {
        val item = items.getJSONObject(i)
        val dates = item.getJSONArray("dates")
        for (j in 0 until dates.length()) {
            val date = dates.getString(j)
            val title = titles[date] ?: continue
            if (!shown.add("$date:${item.getInt("id")}")) continue
            @Suppress("DEPRECATION")
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL) else Notification.Builder(context)
            manager.notify(
                item.getInt("id"),
                builder.setSmallIcon(android.R.drawable.ic_popup_reminder)
                    .setContentTitle(title)
                    .setContentText(item.getString("text"))
                    .setContentIntent(open)
                    .setAutoCancel(true)
                    .build()
            )
        }
    }
    prefs(context).edit().putStringSet("shown", shown).apply()
}

/** Alarm çalınca, telefon yeniden başlayınca ve uygulama güncellenince çalışır. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = checkReminders(context)
}
