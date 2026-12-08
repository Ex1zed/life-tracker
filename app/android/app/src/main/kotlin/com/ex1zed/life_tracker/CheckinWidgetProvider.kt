package com.ex1zed.life_tracker

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.util.AtomicFile
import android.widget.RemoteViews
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class CheckinWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        render(context, manager, ids)

    companion object {
        private fun store(context: Context) =
            AtomicFile(File(context.noBackupFilesDir, "widget-checkin-date"))

        fun updateDate(context: Context, date: String?) {
            val file = store(context)
            if (date == null) {
                file.delete()
            } else {
                val output = file.startWrite()
                try {
                    output.write(date.toByteArray(Charsets.UTF_8))
                    file.finishWrite(output)
                } catch (error: IOException) {
                    file.failWrite(output)
                    throw error
                }
            }
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, CheckinWidgetProvider::class.java))
            render(context, manager, ids)
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            if (ids.isEmpty()) return
            val date = try { store(context).readFully().toString(Charsets.UTF_8) }
                       catch (_: IOException) { null }
            val today = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date())
            val label = if (date == today) R.string.checkin_widget_done else R.string.checkin_widget_pending
            val launch = Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val open = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE)
            val views = RemoteViews(context.packageName, R.layout.checkin_widget).apply {
                setTextViewText(R.id.widget_status, context.getString(label))
                setOnClickPendingIntent(R.id.widget_root, open)
            }
            manager.updateAppWidget(ids, views)
        }
    }
}
