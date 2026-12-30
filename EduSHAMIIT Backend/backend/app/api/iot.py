"""IoT API - Device control via MQTT."""
from fastapi import APIRouter, Depends, HTTPException
from datetime import datetime, timezone
from app.middleware.auth import get_current_user, require_module_rbac
from app.services.supabase_client import get_supabase
from app.services.iot_controller import iot
from app.models import IoTControlRequest, IoTScheduleRequest, GenericResponse
from app.config import settings

router = APIRouter(dependencies=[Depends(require_module_rbac(
        read_keys=("campus.screen.main.view", "biometric_gate.screen.main.view"),
        create_keys=("campus.screen.main.create", "biometric_gate.screen.main.create"),
        update_keys=("campus.screen.main.update", "biometric_gate.screen.main.update"),
        delete_keys=("campus.screen.main.delete", "biometric_gate.screen.main.delete"),
        block_non_staff_writes=True,
    ))])
@router.post("/control", response_model=GenericResponse)
async def control_device(body: IoTControlRequest, user: dict = Depends(get_current_user)):
    if str(user.get("role") or "").lower() not in ("teacher", "admin", "super_admin", "director", "principal"):
        raise HTTPException(status_code=403, detail="Access denied: Only teachers and admins can control IoT devices")
    institute_id = user.get("institute_id")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    result = iot.control_device(f"{institute_id}/{body.room}", body.device, body.action)
    return GenericResponse(success=result.get("ok", False), institute_id=institute_id, data=result)

@router.get("/status/{room}", response_model=GenericResponse)
async def get_device_status(room: str, user: dict = Depends(get_current_user)):
    institute_id = user.get("institute_id")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    status = iot.get_room_status(f"{institute_id}/{room}")
    return GenericResponse(success=True, institute_id=institute_id, data={"room": room, "devices": status})

@router.post("/schedule", response_model=GenericResponse)
async def schedule_device(body: IoTScheduleRequest, user: dict = Depends(get_current_user)):
    if str(user.get("role") or "").lower() not in ("teacher", "admin", "super_admin", "director", "principal"):
        raise HTTPException(status_code=403, detail="Access denied: Only teachers and admins can schedule IoT devices")
    institute_id = user.get("institute_id")
    if not institute_id:
        raise HTTPException(status_code=403, detail="Institute context required")
    sb = get_supabase()
    schedule = {
        "room_id": body.room, "device": body.device, "action": body.action,
        "scheduled_time": body.time, "institute_id": institute_id,
        "created_by": user["id"], "status": "pending",
        "created_at": datetime.now(timezone.utc).isoformat()
    }
    try:
        r = await sb.table("iot_scheduled_actions").insert(schedule).aexecute()
        data = {"schedule": r.data[0] if r.data else {}}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to schedule device action: {str(e)}")
    return GenericResponse(success=True, institute_id=institute_id,
                           data=data, message="Device action scheduled")

@router.get("/devices", response_model=GenericResponse)
async def list_devices(user: dict = Depends(get_current_user)):
    sb = get_supabase()
    r = await sb.table("iot_devices").select("*").eq("institute_id", user.get("institute_id", "")).aexecute()
    return GenericResponse(success=True, institute_id=user.get("institute_id"), data={"devices": r.data or []})
