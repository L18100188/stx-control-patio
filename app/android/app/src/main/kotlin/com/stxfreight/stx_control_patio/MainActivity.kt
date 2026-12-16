package com.stxfreight.stx_control_patio

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Canal de alta prioridad: la notificación suena y aparece arriba de la pantalla
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val canal = NotificationChannel("stx_avisos", "Avisos de patio", NotificationManager.IMPORTANCE_HIGH)
            canal.description = "Unidades esperando autorización, decisiones e incidencias"
            getSystemService(NotificationManager::class.java).createNotificationChannel(canal)
        }
    }
}
