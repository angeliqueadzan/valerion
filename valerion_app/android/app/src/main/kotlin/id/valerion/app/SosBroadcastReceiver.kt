package id.valerion.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import java.util.concurrent.Executors

/**
 * One-tap SOS, deliberately WITHOUT confirmation (FR-06): "...tanpa harus
 * membuka kunci perangkat atau menavigasi ke dalam aplikasi — mengantisipasi
 * kondisi kehilangan kontrol motorik halus yang mendahului sinkop." A
 * confirmation step here would defeat the point of this entry point — that
 * is what distinguishes it from the in-app SOS button, which does have a
 * 15 s countdown + cancel (home_screen.dart::_confirmAndSendSos).
 *
 * Triggered from two places, same receiver: the home-screen widget
 * (SosWidgetProvider) and the FallGuardService persistent-notification
 * action. Runs entirely native — never touches the Flutter engine, so it
 * still works if the app process has been killed.
 */
class SosBroadcastReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_WIDGET_SOS = "id.valerion.app.ACTION_WIDGET_SOS"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_WIDGET_SOS) return

        toast(context, "Mengirim SOS...")

        // Request logic (last-known location only, GPS-less payload allowed —
        // B3) lives in NativeSosClient, shared with the D9 fall fallback.
        Executors.newSingleThreadExecutor().execute {
            val message = when (NativeSosClient.sendSos(context, "sos_manual")) {
                NativeSosClient.Result.DELIVERED -> "SOS terkirim ke Guardian."
                NativeSosClient.Result.NO_CREDENTIALS ->
                    "SOS gagal: belum login atau kredensial tidak terbaca. Buka app lalu login ulang."
                NativeSosClient.Result.FAILED -> "SOS GAGAL terkirim — buka app untuk coba lagi."
            }
            toast(context, message)
        }
    }

    private fun toast(context: Context, message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(context, message, Toast.LENGTH_LONG).show()
        }
    }
}
