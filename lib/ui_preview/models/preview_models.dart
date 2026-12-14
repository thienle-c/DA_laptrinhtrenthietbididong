enum PreviewRole { member, leader }

enum DemoView { content, loading, empty, error }

enum Delivery { sending, sent, failed }

class PreviewUser {
  const PreviewUser(this.name, this.email, this.role);
  final String name;
  final String email;
  final PreviewRole role;
}

class Tour {
  const Tour(
    this.id,
    this.name,
    this.destination,
    this.days,
    this.price,
    this.description,
    this.symbol,
  );
  final String id, name, destination, description, symbol;
  final int days, price;
}

class TravelGroup {
  const TravelGroup(this.id, this.name, this.destination, this.members);
  final String id, name, destination;
  final List<GroupMember> members;
}

class GroupMember {
  const GroupMember(
    this.id,
    this.name,
    this.leader,
    this.location,
    this.updated,
    this.x,
    this.y,
  );
  final String id, name, location, updated;
  final bool leader;
  final double x, y;
}

class Activity {
  const Activity(
    this.id,
    this.day,
    this.time,
    this.name,
    this.location,
    this.description,
    this.status, {
    this.groupId = 'g1',
  });
  final String id, time, name, location, description, status;
  final String groupId;
  final int day;
}

class Booking {
  Booking(
    this.id,
    this.tour,
    this.departure,
    this.people, {
    this.status = 'Chờ xác nhận',
  });
  final String id, departure;
  final Tour tour;
  final int people;
  String status;
}

class PreviewMessage {
  PreviewMessage(this.sender, this.text, this.mine, this.time, this.status);
  final String sender, text, time;
  final bool mine;
  Delivery status;
}

class PreviewNotice {
  PreviewNotice(this.title, this.body, this.time, {this.read = false});
  final String title, body, time;
  bool read;
}

class PreviewReminder {
  PreviewReminder(
    this.activityId,
    this.title,
    this.time, {
    this.minutes = 30,
    this.enabled = true,
  });
  final String activityId;
  String title, time;
  int minutes;
  bool enabled;
}

class AttendanceRecord {
  const AttendanceRecord(this.groupId, this.result, this.time);
  final String groupId, result, time;
}
