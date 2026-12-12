**🚦 RXRail – Railway Proximity IntelAlert System**

**Stay Alert. Stay Safe.**

RXRail is a free, open-source mobile app that warns users when they’re approaching railroad tracks or crossings.
Built with safety, awareness, and real-world impact in mind, RXRail uses real-time GPS and open mapping data to help prevent accidents caused by distraction.

🌍 **Our Mission**

RXRail was inspired by a personal loss that became a call to action:
to prevent distracted-approach accidents at railroad crossings using smart technology and open data.

Our goal is simple:
**Turn awareness into safety — because one alert can save a life.**

⭐ **Key Features**

🚨 **Crossing Alerts**

A loud alert, a spoken warning and vibration as you approach a railroad crossing (200 m ahead by default, adjustable in settings). Alerts sound in vibrate mode and come through Do Not Disturb.

📡 **Background Operation**

RXRail keeps monitoring while minimized or locked, and restarts itself if the phone shuts it down. It needs "Allow all the time" location access and an exemption from battery optimization.

🛑 **Stopped on the Tracks**

Warns you if you come to a stop on a crossing, and gives extra advice at passive crossings (no gates or lights).

🗺️ **Offline Mode**

Download a whole state's map and crossings once; alerts keep working with no signal.

🚗 **Park Reminder**

After you park, a reminder to check for kids, pets and belongings.

⚠️ **Crash Hotspots** (beta, opt-in)

Advisories and map markers for road segments with a history of crashes, downloaded per state.

📰 **Crash News & Safety Tips Videos**

Recent crossing incidents for your state from Federal Railroad Administration records, plus rail safety videos.

🧭 **Open Data**

Crossings from the FRA Grade Crossing Inventory; maps from OpenStreetMap and OpenRailwayMap. U.S. coverage.

📱 **Platforms**

Android today. The iOS project is set up but not yet released.

🧰 Technology Stack

RXRail is built using a modern, robust, and fully open-source foundation.


| Component         | Technology                                        |
| ----------------- | ------------------------------------------------- |
| **Frontend**      | Flutter (Dart)                                    |
| **Backend**       | None: data is fetched from public sources and stored on the device |
| **Mapping**       | OpenStreetMap, OpenRailwayMap (flutter_map, offline tile cache) |
| **Routing / GPS** | OSRM Engine, geolocator                           |
| **Data Feeds**    | FRA Grade Crossing Inventory and incident records (data.transportation.gov), YouTube safety videos |
| **Hosting**       | GitHub Pages / rxrail.org                         |


📲 ****Download the App****

Android APK: see https://rxrail.org. To build from source:
#  
    git clone https://github.com/metviz/rxrailnew.git
  
    cd rxrailnew
  
    flutter pub get
  
    flutter run


📘 ****Documentation****

# ****RXRail Architecture Overview****

                +-----------------------+
                | FRA Crossing Inventory|
                +-----------+-----------+
                            |
                            | data.transportation.gov
                            |
                +-----------v-----------+
                |   Data Processing     |
                |  (Crossing Parsing)   |
                +-----------+-----------+
                            |
                            | GPS Location Stream
                            |
                +-----------v-----------+
                |  IntelAlert Engine    |
                | (Proximity Detection) |
                +-----------+-----------+
                            |
                            |
                +-----------v-----------+
                |   Mobile UI (Flutter) |
                +-----------------------+

Data Pipeline

IntelAlert Logic

Safety Disclaimer

User Flow & Screenshots (coming soon)

⚖️ ****Disclaimer****

RXRail uses publicly available government and community-sourced data.
While we strive for accuracy, some data may be incomplete or outdated.
RXRail is intended as a **supplemental safety tool**, not a replacement for personal awareness, official signage, or emergency instructions.

In emergencies, always contact the ****railroad’s posted emergency number or local authorities****.

🤝 ****Contributing****

RXRail is fully open-source and welcomes contributions.
To get involved:
Fork the repository
Create a branch
Make improvements
Submit a pull request

🧡 ****Acknowledgments****

Thank you to:
OpenStreetMap & OpenRailwayMap contributors
FRA & NHTSA for public safety data
The open-source community
The Congressional App Challenge for inspiration

🌐 **Links**

🌎 **Website**: https://rxrail.org

🐙 **GitHub**: https://github.com/metviz/rxrailnew

---

> Parts of the codebase in this repository were developed with the assistance of [Claude Code](https://claude.ai/code) by Anthropic.
