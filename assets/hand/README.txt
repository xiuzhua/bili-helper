认手用的四个模型，都是 Google MediaPipe 的，Apache License 2.0（全文见 LICENSE.txt），内容一个字节没改，只换了文件名。
Copyright Google LLC / The MediaPipe Authors

取自 https://storage.googleapis.com/mediapipe-models/gesture_recognizer/gesture_recognizer/float16/latest/gesture_recognizer.task
（一个压缩包，里面还套着两个压缩包）2026-12-24 下载

palm.tflite   = hand_landmarker.task / hand_detector.tflite              找手掌
hand.tflite   = hand_landmarker.task / hand_landmarks_detector.tflite    描 21 个关节
embed.tflite  = hand_gesture_recognizer.task / gesture_embedder.tflite   关节变成一串数
sort.tflite   = hand_gesture_recognizer.task / canned_gesture_classifier.tflite  认是哪个手势
