from flask import Flask, request, jsonify
import pyodbc

app = Flask(__name__)

CONN_STR = (
    "DRIVER={ODBC Driver 18 for SQL Server};"
    r"SERVER=.\SQLEXPRESS;"
    "DATABASE=HighwayRacerDB;"
    "Trusted_Connection=yes;"
    "TrustServerCertificate=yes;"
)

@app.route("/save_run", methods=["POST"])
def save_run():
    data = request.get_json(force=True)
    with pyodbc.connect(CONN_STR) as conn:
        cur = conn.cursor()
        cur.execute(
            "INSERT INTO RunStats (DistanceMeters, SpeedKmh, ZoneName) VALUES (?, ?, ?)",
            int(data.get("distance", 0)),
            int(data.get("speed", 0)),
            str(data.get("zone", "SUBURBAN CITY")),
        )
        conn.commit()
    return jsonify({"status": "saved"})

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5050)