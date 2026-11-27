/*
  AME Rabbit Smart Farm — ESP32 environment node (MQTT)

  Publishes JSON every PUBLISH_MS to MQTT_TOPIC, in the format the app expects:
    {"location":"hall-1","temp_c":24.3,"humidity_pct":61.0,"nh3_ppm":4.1,"co2_ppm":850,
     "light_lux":42,"water_flow_lpm":0.8,"power_ok":1,"fan_ok":1}
  Only sensors that are actually connected are sent: a missing sensor is
  omitted, never replaced by a made-up value.

  Hardware (choose what you have; enable with the #define switches):
    - SHT31 (I2C, 0x44)            : temperature + humidity  (recommended)
    - DHT22 on GPIO 4              : temperature + humidity  (cheaper)
    - MQ-137 analog on GPIO 34     : ammonia — MUST be calibrated (R0) in clean air;
                                     uncalibrated MQ readings are indicative only
    - MH-Z19B on UART2 (16/17)     : CO2 (NDIR)
    - BH1750 (I2C, 0x23)           : light (lux)
    - YF-S201 flow sensor GPIO 27  : drinking-water flow
    - Digital inputs GPIO 25 / 26  : mains power present / fan running (opto/relay)

  Libraries (Arduino Library Manager): PubSubClient, ArduinoJson (v7),
  Adafruit SHT31, DHT sensor library, BH1750, MH-Z19 (WifWaf).
*/
#include <WiFi.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>
#include <Wire.h>

// ------------------------------------------------------------ configuration
#define USE_SHT31   1
#define USE_DHT22   0
#define USE_MQ137   0
#define USE_MHZ19   0
#define USE_BH1750  0
#define USE_FLOW    0
#define USE_STATUS  1

const char* WIFI_SSID   = "YOUR_WIFI";
const char* WIFI_PASS   = "YOUR_PASSWORD";
const char* MQTT_HOST   = "192.168.1.10";   // broker on the farm LAN (e.g. Mosquitto)
const int   MQTT_PORT   = 1883;
const char* MQTT_USER   = "";               // leave empty if broker allows anonymous
const char* MQTT_PASS   = "";
const char* MQTT_TOPIC  = "ame/farm/sensors";
const char* LOCATION    = "hall-1";
const unsigned long PUBLISH_MS = 60000;

// MQ-137 calibration — measure R0 in clean air and set it here.
const float MQ_RL_KOHM = 10.0;
const float MQ_R0_KOHM = 0.0;   // 0 = not calibrated -> ammonia is NOT published
// Datasheet curve for NH3 (log-log fit): ppm = A * (Rs/R0)^B — verify for your module.
const float MQ_A = 102.2, MQ_B = -2.473;

#if USE_SHT31
#include <Adafruit_SHT31.h>
Adafruit_SHT31 sht = Adafruit_SHT31();
#endif
#if USE_DHT22
#include <DHT.h>
DHT dht(4, DHT22);
#endif
#if USE_BH1750
#include <BH1750.h>
BH1750 lightMeter;
#endif
#if USE_MHZ19
#include <MHZ19.h>
MHZ19 mhz;
HardwareSerial co2Serial(2);
#endif
#if USE_FLOW
volatile unsigned long flowPulses = 0;
void IRAM_ATTR onFlowPulse() { flowPulses++; }
#endif

WiFiClient net;
PubSubClient mqtt(net);
unsigned long lastPub = 0;

void connectWifi() {
  if (WiFi.status() == WL_CONNECTED) return;
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  for (int i = 0; i < 40 && WiFi.status() != WL_CONNECTED; i++) delay(500);
}

void connectMqtt() {
  while (!mqtt.connected()) {
    String id = "ame-esp32-" + String((uint32_t)ESP.getEfuseMac(), HEX);
    bool ok = strlen(MQTT_USER) ? mqtt.connect(id.c_str(), MQTT_USER, MQTT_PASS) : mqtt.connect(id.c_str());
    if (!ok) delay(3000);
  }
}

void setup() {
  Serial.begin(115200);
  Wire.begin();
#if USE_SHT31
  if (!sht.begin(0x44)) Serial.println("SHT31 not found");
#endif
#if USE_DHT22
  dht.begin();
#endif
#if USE_BH1750
  lightMeter.begin();
#endif
#if USE_MHZ19
  co2Serial.begin(9600, SERIAL_8N1, 16, 17);
  mhz.begin(co2Serial);
  mhz.autoCalibration(false);
#endif
#if USE_FLOW
  pinMode(27, INPUT_PULLUP);
  attachInterrupt(digitalPinToInterrupt(27), onFlowPulse, FALLING);
#endif
#if USE_STATUS
  pinMode(25, INPUT_PULLDOWN);
  pinMode(26, INPUT_PULLDOWN);
#endif
  connectWifi();
  mqtt.setServer(MQTT_HOST, MQTT_PORT);
}

void loop() {
  connectWifi();
  connectMqtt();
  mqtt.loop();
  if (millis() - lastPub < PUBLISH_MS) return;
  unsigned long elapsed = millis() - lastPub;
  lastPub = millis();

  JsonDocument doc;
  doc["location"] = LOCATION;
#if USE_SHT31
  float t = sht.readTemperature(), h = sht.readHumidity();
  if (!isnan(t)) doc["temp_c"] = t;
  if (!isnan(h)) doc["humidity_pct"] = h;
#elif USE_DHT22
  float t = dht.readTemperature(), h = dht.readHumidity();
  if (!isnan(t)) doc["temp_c"] = t;
  if (!isnan(h)) doc["humidity_pct"] = h;
#endif
#if USE_MQ137
  if (MQ_R0_KOHM > 0) {
    float v = analogReadMilliVolts(34) / 1000.0;
    if (v > 0.05) {
      float rs = (3.3 - v) / v * MQ_RL_KOHM;
      doc["nh3_ppm"] = MQ_A * pow(rs / MQ_R0_KOHM, MQ_B);
    }
  }
#endif
#if USE_MHZ19
  int co2 = mhz.getCO2();
  if (co2 > 0) doc["co2_ppm"] = co2;
#endif
#if USE_BH1750
  float lux = lightMeter.readLightLevel();
  if (lux >= 0) doc["light_lux"] = lux;
#endif
#if USE_FLOW
  noInterrupts();
  unsigned long p = flowPulses;
  flowPulses = 0;
  interrupts();
  // YF-S201: ~7.5 pulses per second per L/min (calibrate for your sensor)
  doc["water_flow_lpm"] = (p / (elapsed / 1000.0)) / 7.5;
#endif
#if USE_STATUS
  doc["power_ok"] = digitalRead(25) ? 1 : 0;
  doc["fan_ok"] = digitalRead(26) ? 1 : 0;
#endif
  char buf[384];
  size_t n = serializeJson(doc, buf);
  mqtt.publish(MQTT_TOPIC, buf, n);
  Serial.println(buf);
}
