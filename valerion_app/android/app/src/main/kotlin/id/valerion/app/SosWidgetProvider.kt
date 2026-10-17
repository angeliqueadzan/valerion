package id.valerion.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Home-screen SOS widget (FR-17). One button, one tap, no confirmation —
 * broadcasts to [SosBroadcastReceiver], the same native, Flutter-independent
 * path the lock-screen notification action uses
 * (FallGuardService.buildNotification()).
 */
class SosWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            val intent = Intent(context, SosBroadcastReceiver::class.java).apply {
                action = SosBroadcastReceiver.ACTION_WIDGET_SOS
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val views = RemoteViews(context.packageName, R.layout.sos_widget_layout)
            views.setOnClickPendingIntent(R.id.sos_widget_button, pendingIntent)
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
