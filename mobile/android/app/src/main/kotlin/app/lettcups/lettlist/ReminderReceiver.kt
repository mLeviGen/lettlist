package app.lettcups.lettlist

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

class ReminderReceiver : BroadcastReceiver() {
    data class Alert(val id: String, val at: Long, val title: String, val body: String)

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            val alerts = read(context)
            schedule(context, alerts)
            return
        }
        val id = intent.data?.lastPathSegment ?: return
        if (!id.startsWith("task/") && !id.startsWith("sequel/")) return
        val at = intent.getLongExtra("at", 0)
        val current = read(context).find { it.id == id && it.at == at } ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return

        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        val channel = "lettlist_reminders"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(channel, "LettList", NotificationManager.IMPORTANCE_HIGH))
        }
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(context, channel)
            else Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        manager.notify(id, 1, builder.setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(current.title).setContentText(current.body).setContentIntent(open)
            .setAutoCancel(true).build())
        prefs(context).edit().putLong("fired/$id", at).apply()
    }

    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("alerts", Context.MODE_PRIVATE)

        private fun read(context: Context): List<Alert> {
            val array = JSONArray(prefs(context).getString("list", "[]"))
            return (0 until array.length()).map { position ->
                val row = array.getJSONObject(position)
                Alert(row.getString("id"), row.getLong("at"), row.getString("title"), row.getString("body"))
            }
        }

        private fun pending(context: Context, alert: Alert): PendingIntent {
            val intent = Intent(context, ReminderReceiver::class.java).apply {
                data = Uri.Builder().scheme("lettlist").authority("alert").appendPath(alert.id).build()
                putExtra("at", alert.at)
            }
            return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        fun update(context: Context, next: List<Alert>) {
            val saved = read(context)
            val manager = context.getSystemService(AlarmManager::class.java)
            val removed = saved.filter { old -> next.none { it.id == old.id && it.at == old.at } }
            val edits = prefs(context).edit()
            for (alert in removed) {
                manager.cancel(pending(context, alert))
                if (next.none { it.id == alert.id }) edits.remove("fired/${alert.id}")
            }
            val array = JSONArray()
            next.forEach { alert -> array.put(JSONObject().put("id", alert.id).put("at", alert.at)
                .put("title", alert.title).put("body", alert.body)) }
            edits.putString("list", array.toString()).apply()
            schedule(context, next)
        }

        private fun schedule(context: Context, alerts: List<Alert>) {
            val manager = context.getSystemService(AlarmManager::class.java)
            val stored = prefs(context)
            val now = System.currentTimeMillis()
            for (alert in alerts) {
                if (!alert.id.startsWith("task/") && !alert.id.startsWith("sequel/")) continue
                if (stored.getLong("fired/${alert.id}", 0L) == alert.at) continue
                val at = maxOf(alert.at, now + 250)
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending(context, alert))
            }
        }
    }
}
