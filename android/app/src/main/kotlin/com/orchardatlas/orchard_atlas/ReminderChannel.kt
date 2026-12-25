package com.orchardatlas.orchard_atlas

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

class ReminderChannel(private val activity: MainActivity) : MethodChannel.MethodCallHandler {
    private var permission: MethodChannel.Result? = null
    override fun onMethodCall(call: MethodCall,result: MethodChannel.Result) {
        when(call.method) {
            "clear" -> {
                val prefs=activity.getSharedPreferences("orchard-reminders",Context.MODE_PRIVATE)
                for(scope in prefs.all.keys)ReminderReceiver.replace(activity,scope,JSONArray(),false)
                prefs.edit().clear().commit();result.success(null)
            }
            "permission" -> {
                if(Build.VERSION.SDK_INT>=33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) {
                    if(permission!=null){result.error("busy","Permission request already open",null);return}
                    permission=result;activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS),9402)
                } else result.success(activity.getSystemService(NotificationManager::class.java).areNotificationsEnabled())
            }
            "replace" -> {
                try {
                    val scope=call.argument<String>("orchard") ?: error("No orchard")
                    val records=JSONArray(call.argument<List<Map<String,Any>>>("notifications") ?: emptyList<Map<String,Any>>())
                    ReminderReceiver.replace(activity,scope,records);result.success(null)
                }catch(_:Exception){result.error("reminder_failed","Could not schedule reminders",null)}
            }
            else -> result.notImplemented()
        }
    }
    fun permissionResult(code:Int,grants:IntArray):Boolean {
        if(code!=9402)return false
        permission?.success(grants.isNotEmpty() && grants[0]==PackageManager.PERMISSION_GRANTED);permission=null;return true
    }
}
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences("orchard-reminders",Context.MODE_PRIVATE)
        if(intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            for((scope,value) in prefs.all) if(value is String) {
                val records = JSONArray(value)
                // Cancel alarms installed by releases that scheduled one per record.
                if(intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
                    val manager = context.getSystemService(AlarmManager::class.java)
                    for(i in 0 until records.length()) {
                        val id = records.getJSONObject(i).getString("id")
                        val old = Intent(context,ReminderReceiver::class.java).apply {
                            data = Uri.parse("orchard-reminder://$scope/$id")
                        }
                        PendingIntent.getBroadcast(context,0,old,PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)?.let { manager.cancel(it) }
                    }
                }
                arm(context,scope,records)
            }
            return
        }
        val scope = intent.getStringExtra("scope") ?: return
        val records = JSONArray(prefs.getString(scope,"[]"))
        val remaining = dispatch(context,scope,records)
        prefs.edit().putString(scope,remaining.toString()).apply()
        arm(context,scope,remaining)
    }

    companion object {
        private const val CHANNEL = "orchard-schedule-v2"
        private fun show(context:Context,scope:String,row:JSONObject) {
            val manager=context.getSystemService(NotificationManager::class.java)
            if(Build.VERSION.SDK_INT>=26) manager.createNotificationChannel(
                NotificationChannel(CHANNEL,"Tasks, projects and baking",NotificationManager.IMPORTANCE_HIGH))
            val launch=context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
            val open=PendingIntent.getActivity(context,0,launch,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val builder=if(Build.VERSION.SDK_INT>=26) Notification.Builder(context,CHANNEL) else Notification.Builder(context)
            val body=row.getString("body")
            val notification=builder.setSmallIcon(android.R.drawable.ic_menu_agenda)
                .setContentTitle(row.getString("title")).setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setCategory(Notification.CATEGORY_REMINDER).setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL).setContentIntent(open).setAutoCancel(true).build()
            try { manager.notify(scope+"/"+row.getString("id"),0,notification) } catch(_:SecurityException){}
        }

        // Keep one wake-up per orchard. Drain simultaneous or delayed alarms together.
        private fun dispatch(context:Context,scope:String,records:JSONArray):JSONArray {
            val now=System.currentTimeMillis()
            val remaining=JSONArray()
            for(i in 0 until records.length()) {
                val r=records.getJSONObject(i)
                if(r.getLong("time")<=now) show(context,scope,r) else remaining.put(r)
            }
            return remaining
        }

        fun replace(context:Context,scope:String,records:JSONArray,deliverDue:Boolean=true) {
            val prefs=context.getSharedPreferences("orchard-reminders",Context.MODE_PRIVATE)
            val next=records.toString()
            val prior=prefs.getString(scope,"[]")
            if(prior==next)return
            // A minute tick can arrive before Android delivers an inexact alarm.
            if(deliverDue) dispatch(context,scope,JSONArray(prior))
            prefs.edit().putString(scope,next).apply()
            arm(context,scope,records)
        }

        private fun arm(context:Context,scope:String,records:JSONArray) {
            val manager=context.getSystemService(AlarmManager::class.java)
            val intent=Intent(context,ReminderReceiver::class.java).apply {
                data=Uri.Builder().scheme("orchard-schedule").authority("next").appendPath(scope).build()
                putExtra("scope",scope)
            }
            val pending=PendingIntent.getBroadcast(context,0,intent,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            if(records.length()==0) { manager.cancel(pending); return }
            val time=records.getJSONObject(0).getLong("time")
            if(Build.VERSION.SDK_INT<31 || manager.canScheduleExactAlarms()) {
                try {
                    manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,time,pending)
                    return
                } catch(_:SecurityException){}
            }
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,time,pending)
        }
    }
}
