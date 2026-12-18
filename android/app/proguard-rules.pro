-keep class org.tensorflow.lite.** { *; }
-keep class com.google.ai.edge.litert.** { *; }
-keep class com.pravera.flutter_foreground_task.** { *; }
-keepclassmembers class * {
    native <methods>;
}
-keepattributes Signature, InnerClasses, EnclosingMethod
