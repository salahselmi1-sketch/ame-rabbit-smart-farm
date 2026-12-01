/*
  AME Rabbit Smart Farm — ESP32 environment node over Bluetooth LE
  (use when there is no Wi-Fi in the barn).

  GATT service 9b7e0001-5c2a-4e2f-9a43-5a8f2a6b0a01
    characteristic 9b7e0002-5c2a-4e2f-9a43-5a8f2a6b0a01 (READ | NOTIFY)
  Every PUBLISH_MS the node notifies one JSON object terminated by '\n':
    {"location":"hall-1","temp_c":24.3,"humidity_pct":61.0}
  Only sensors actually connected are sent. Long messages are split into
  chunks; the app reassembles them up to the newline.

  Board: any ESP32 (Arduino core 2.x/3.x, built-in BLE library).
  Libraries: ArduinoJson (v7), Adafruit SHT31 (optional).
*/
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>
#include <ArduinoJson.h>
#include <Wire.h>

#define USE_SHT31 1
const char* DEVICE_NAME = "AME-Sensor-1";
const char* LOCATION = "hall-1";
const unsigned long PUBLISH_MS = 30000;

#define SERVICE_UUID "9b7e0001-5c2a-4e2f-9a43-5a8f2a6b0a01"
#define DATA_UUID    "9b7e0002-5c2a-4e2f-9a43-5a8f2a6b0a01"

#if USE_SHT31
#include <Adafruit_SHT31.h>
Adafruit_SHT31 sht = Adafruit_SHT31();
#endif

BLECharacteristic* dataChar = nullptr;
bool clientConnected = false;
unsigned long lastPub = 0;

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* s) override { clientConnected = true; }
  void onDisconnect(BLEServer* s) override {
    clientConnected = false;
    BLEDevice::startAdvertising();  // allow the phone to reconnect
  }
};

void setup() {
  Serial.begin(115200);
  Wire.begin();
#if USE_SHT31
  if (!sht.begin(0x44)) Serial.println("SHT31 not found");
#endif
  BLEDevice::init(DEVICE_NAME);
  BLEDevice::setMTU(247);
  BLEServer* server = BLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());
  BLEService* svc = server->createService(SERVICE_UUID);
  dataChar = svc->createCharacteristic(DATA_UUID, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  dataChar->addDescriptor(new BLE2902());
  svc->start();
  BLEAdvertising* adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(SERVICE_UUID);
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();
}

void loop() {
  if (millis() - lastPub < PUBLISH_MS) { delay(50); return; }
  lastPub = millis();
  JsonDocument doc;
  doc["location"] = LOCATION;
#if USE_SHT31
  float t = sht.readTemperature(), h = sht.readHumidity();
  if (!isnan(t)) doc["temp_c"] = t;
  if (!isnan(h)) doc["humidity_pct"] = h;
#endif
  String msg;
  serializeJson(doc, msg);
  msg += "\n";
  dataChar->setValue((uint8_t*)msg.c_str(), msg.length());
  if (clientConnected) {
    // send in 180-byte chunks (fits any negotiated MTU >= 185)
    for (size_t i = 0; i < msg.length(); i += 180) {
      String part = msg.substring(i, i + 180);
      dataChar->setValue((uint8_t*)part.c_str(), part.length());
      dataChar->notify();
      delay(20);
    }
  }
  Serial.print(msg);
}
